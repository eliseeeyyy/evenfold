// Talking to Claude (Anthropic's Messages API) through Anthropic's official SDK.
//
// - The API key comes from the ANTHROPIC_API_KEY secret, never from the code.
// - Every request counts towards a hard cap of 400 a day (UK days, see `ukDate`). When it's
//   reached, no more requests are sent until midnight UK time.
// - A request that fails for a temporary reason (busy: 429, Anthropic's side: 5xx, or the
//   connection dropped) is tried once more after a short wait. Never more than once.
// - Each request's tokens are logged and added to the day's total, for /v1/health.
import Anthropic from "@anthropic-ai/sdk";
import { ukDate } from "./time";

/** The model that writes the Folds. */
export const model = "claude-haiku-5-5";
/** The most Claude requests a day, across all countries (retries count too). */
export const dailyRequestCap = 400;
/** Claude Haiku 5.5's price in US dollars per million tokens (for prompts under 100K tokens). */
export const pricePerMillion = { input: 0.1, output: 0.5 };

/** Thrown when the day's 400 requests are used up. */
export class DailyCapReached extends Error {
  constructor() {
    super(`Daily cap of ${dailyRequestCap} Claude requests reached`);
  }
}

/** A client for one run. `maxRetries: 0` because the one retry is done below, so each try is counted. */
export function makeClient(apiKey: string): Anthropic {
  return new Anthropic({ apiKey, maxRetries: 0, timeout: 90_000 });
}

/**
 * Counts one request for today, unless today's cap is reached. Done in one database step,
 * so two Folds being made at the same time can't both squeeze past the cap.
 * Returns false when the cap is reached.
 */
async function reserveRequest(db: D1Database): Promise<boolean> {
  const row = await db
    .prepare(
      `INSERT INTO claude_usage (day, requests) VALUES (?, 1)
       ON CONFLICT (day) DO UPDATE SET requests = requests + 1 WHERE requests < ?
       RETURNING requests`,
    )
    .bind(ukDate(), dailyRequestCap)
    .first<{ requests: number }>();
  return row !== null;
}

/** Takes back a counted request that never reached Claude (the connection failed), so it doesn't use up the cap. */
async function refundRequest(db: D1Database): Promise<void> {
  await db.prepare("UPDATE claude_usage SET requests = MAX(requests - 1, 0) WHERE day = ?").bind(ukDate()).run();
}

/** What a Claude request was for, so /v1/health can show each one's cost. */
export type UsageKind = "fold" | "simple" | "europe" | "clues";

/** Adds a request's tokens to today's total, and to the total for its kind of work. */
async function recordTokens(db: D1Database, kind: UsageKind, inputTokens: number, outputTokens: number): Promise<void> {
  await db.batch([
    db
      .prepare("UPDATE claude_usage SET input_tokens = input_tokens + ?, output_tokens = output_tokens + ? WHERE day = ?")
      .bind(inputTokens, outputTokens, ukDate()),
    db
      .prepare(
        `INSERT INTO claude_usage_by_kind (day, kind, requests, input_tokens, output_tokens) VALUES (?, ?, 1, ?, ?)
         ON CONFLICT (day, kind) DO UPDATE SET requests = requests + 1,
           input_tokens = input_tokens + excluded.input_tokens, output_tokens = output_tokens + excluded.output_tokens`,
      )
      .bind(ukDate(), kind, inputTokens, outputTokens),
  ]);
}

/** True for errors worth one more try: too busy (429), a problem on Anthropic's side (5xx), or no connection. */
function isTemporary(error: unknown): boolean {
  if (error instanceof Anthropic.APIConnectionError) return true; // includes timeouts
  if (error instanceof Anthropic.RateLimitError) return true;
  if (error instanceof Anthropic.APIError && typeof error.status === "number" && error.status >= 500) return true;
  return false;
}

/** How long to wait before the one retry: what Anthropic asks for ("retry-after"), at most 10 seconds, else 2. */
function waitBeforeRetry(error: unknown): number {
  if (error instanceof Anthropic.APIError) {
    const seconds = Number(error.headers?.get("retry-after"));
    if (seconds > 0) return Math.min(seconds, 10) * 1000;
  }
  return 2000;
}

/**
 * Sends one request (`client.messages.parse`, which also reads the JSON answer), with at most
 * one retry for temporary errors. Throws `DailyCapReached` when the day's cap is used up.
 * - Parameter label: what the request is for, e.g. `gb "Reform UK…"`, for the logs.
 * - Parameter kind: which kind of work it's for (fold, simple, europe or clues), for /v1/health.
 */
export async function ask<Params extends Parameters<Anthropic["messages"]["parse"]>[0]>(
  client: Anthropic,
  db: D1Database,
  params: Params,
  label: string,
  kind: UsageKind = "fold",
) {
  for (let attempt = 1; ; attempt++) {
    if (!(await reserveRequest(db))) throw new DailyCapReached();
    try {
      const response = await client.messages.parse(params);
      const { input_tokens: inputTokens, output_tokens: outputTokens } = response.usage;
      await recordTokens(db, kind, inputTokens, outputTokens);
      const cost = (inputTokens * pricePerMillion.input + outputTokens * pricePerMillion.output) / 1_000_000;
      console.log(
        `[Claude] ${label} · try ${attempt} · ${inputTokens} in + ${outputTokens} out tokens · ` +
          `$${cost.toFixed(5)} · stop: ${response.stop_reason}`,
      );
      return response;
    } catch (error) {
      // No connection (e.g. Cloudflare's limit on outgoing requests) or a wrong API key:
      // Claude never worked on it, so it isn't counted.
      if (error instanceof Anthropic.APIConnectionError || error instanceof Anthropic.AuthenticationError) await refundRequest(db);
      if (attempt === 1 && isTemporary(error)) {
        const wait = waitBeforeRetry(error);
        console.warn(`[Claude] ${label} · temporary error (${describe(error)}), trying once more in ${wait / 1000} s`);
        await new Promise((resolve) => setTimeout(resolve, wait));
        continue;
      }
      throw error;
    }
  }
}

/** A short description of an error for the logs. */
export function describe(error: unknown): string {
  if (error instanceof Anthropic.APIError) return `${error.status ?? "no connection"} ${error.name}`;
  return error instanceof Error ? error.message : String(error);
}
