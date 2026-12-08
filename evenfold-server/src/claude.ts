// Talking to Claude (Anthropic's Messages API) through Anthropic's official SDK.
//
// - The API key comes from the ANTHROPIC_API_KEY secret, never from the code.
// - Every request counts towards a hard cap of 300 a day (UK days, see `ukDate`). When it's
//   reached, no more requests are sent until midnight UK time. One day can have a different cap
//   (a row in `daily_cap_overrides`, e.g. for testing); it goes back to 300 the next day by itself.
// - A request that fails for a temporary reason (busy: 429, Anthropic's side: 5xx, or the
//   connection dropped) is tried once more after a short wait. Never more than once.
// - The long instructions at the start of each request are cached by Anthropic (prompt caching,
//   see `cachedSystem`): the first request in 5 minutes pays 1.25× for them, every later one 0.1×.
// - Each request's tokens are logged and added to the day's total, for /v1/health.
import Anthropic from "@anthropic-ai/sdk";
import { ukDate } from "./time";

/** The model that writes the Folds. */
export const model = "claude-haiku-5-5";
/** The most Claude requests a day, across all countries (retries and batch requests count too). */
export const dailyRequestCap = 300;
/** A "[Cap]" warning is logged (and shown in /v1/health) once this share of the day's cap is used. */
export const capWarningShare = 0.8;
/**
 * Claude Haiku 5.5's price in US dollars per million tokens (for prompts under 100K tokens).
 * Cached instructions cost 1.25× the input price the first time (written) and 0.1× after (read).
 */
export const pricePerMillion = { input: 0.1, output: 0.5, cacheWrite: 0.125, cacheRead: 0.01 };

/** Thrown when the day's requests are used up. */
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
 * Long instructions that are the same in every request, marked for Anthropic's prompt caching.
 * (Caching needs at least 512 tokens on Claude Haiku 5.5; shorter ones are simply not cached.)
 */
export function cachedSystem(text: string): Anthropic.TextBlockParam[] {
  return [{ type: "text", text, cache_control: { type: "ephemeral" } }];
}

/** Today's cap: a one-day override from `daily_cap_overrides` if there is one, otherwise `dailyRequestCap`. */
export async function todaysCap(db: D1Database): Promise<number> {
  const row = await db.prepare("SELECT cap FROM daily_cap_overrides WHERE day = ?").bind(ukDate()).first<{ cap: number }>();
  return row?.cap ?? dailyRequestCap;
}

/**
 * Counts `count` requests for today, unless that would pass today's cap. Done in one database step,
 * so requests made at the same time can't squeeze past the cap. Returns false when the cap is reached.
 */
export async function reserveRequests(db: D1Database, count = 1): Promise<boolean> {
  const row: { requests: number } | null = await db
    .prepare(
      `INSERT INTO claude_usage (day, requests) VALUES (?, ?)
       ON CONFLICT (day) DO UPDATE SET requests = requests + excluded.requests
         WHERE requests + excluded.requests <= COALESCE((SELECT cap FROM daily_cap_overrides WHERE day = excluded.day), ?)
       RETURNING requests`,
    )
    .bind(ukDate(), count, dailyRequestCap)
    .first<{ requests: number }>();
  if (row === null) return false;
  // Just passed 80% of today's cap: warn once (only the request that crosses the line logs it).
  const cap = await todaysCap(db);
  const line = Math.ceil(cap * capWarningShare);
  if (row.requests >= line && row.requests - count < line) {
    console.warn(`[Cap] ${row.requests} of today's ${cap} Claude requests used (${Math.round((row.requests / cap) * 100)}%): new requests stop at ${cap} until midnight UK time`);
  }
  return true;
}

/** Takes back a counted request that never reached Claude (the connection failed), so it doesn't use up the cap. */
async function refundRequest(db: D1Database): Promise<void> {
  await db.prepare("UPDATE claude_usage SET requests = MAX(requests - 1, 0) WHERE day = ?").bind(ukDate()).run();
}

/** What a Claude request was for, so /v1/health can show each one's cost. */
export type UsageKind = "fold" | "simple" | "europe" | "clues";

/** A request's token counts (cached instructions counted apart, as they're priced apart). */
export interface Tokens {
  input: number;
  output: number;
  cacheWrite: number;
  cacheRead: number;
}

/** The tokens in an API answer's `usage`. */
export function tokensOf(usage: Anthropic.Usage): Tokens {
  return {
    input: usage.input_tokens,
    output: usage.output_tokens,
    cacheWrite: usage.cache_creation_input_tokens ?? 0,
    cacheRead: usage.cache_read_input_tokens ?? 0,
  };
}

/** What these tokens cost in US dollars. `priceFactor` is 0.5 for the Batches API (half price). */
export function costOf(tokens: Tokens, priceFactor = 1): number {
  const dollars =
    tokens.input * pricePerMillion.input +
    tokens.output * pricePerMillion.output +
    tokens.cacheWrite * pricePerMillion.cacheWrite +
    tokens.cacheRead * pricePerMillion.cacheRead;
  return (dollars / 1_000_000) * priceFactor;
}

/** Adds a request's tokens to today's total, and to the total for its kind of work. */
export async function recordTokens(db: D1Database, kind: UsageKind, tokens: Tokens): Promise<void> {
  await db.batch([
    db
      .prepare(
        `UPDATE claude_usage SET input_tokens = input_tokens + ?, output_tokens = output_tokens + ?,
           cache_write_tokens = cache_write_tokens + ?, cache_read_tokens = cache_read_tokens + ? WHERE day = ?`,
      )
      .bind(tokens.input, tokens.output, tokens.cacheWrite, tokens.cacheRead, ukDate()),
    db
      .prepare(
        `INSERT INTO claude_usage_by_kind (day, kind, requests, input_tokens, output_tokens, cache_write_tokens, cache_read_tokens)
         VALUES (?, ?, 1, ?, ?, ?, ?)
         ON CONFLICT (day, kind) DO UPDATE SET requests = requests + 1,
           input_tokens = input_tokens + excluded.input_tokens, output_tokens = output_tokens + excluded.output_tokens,
           cache_write_tokens = cache_write_tokens + excluded.cache_write_tokens,
           cache_read_tokens = cache_read_tokens + excluded.cache_read_tokens`,
      )
      .bind(ukDate(), kind, tokens.input, tokens.output, tokens.cacheWrite, tokens.cacheRead),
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
 * - Parameter onText: if given, the answer is streamed (`client.messages.stream`, which works with
 *   structured output too: the JSON arrives piece by piece, and is still checked and read at the end).
 *   Called with all the text so far, each time more arrives.
 */
export async function ask<Params extends Parameters<Anthropic["messages"]["parse"]>[0]>(
  client: Anthropic,
  db: D1Database,
  params: Params,
  label: string,
  kind: UsageKind = "fold",
  onText?: (soFar: string) => void,
) {
  for (let attempt = 1; ; attempt++) {
    if (!(await reserveRequests(db))) throw new DailyCapReached();
    try {
      const response = onText
        ? await client.messages.stream(params).on("text", (_delta, soFar) => onText(soFar)).finalMessage()
        : await client.messages.parse(params);
      const tokens = tokensOf(response.usage);
      await recordTokens(db, kind, tokens);
      console.log(
        `[Claude] ${label} · try ${attempt} · ${tokens.input} in + ${tokens.output} out tokens · ` +
          `cached ${tokens.cacheRead} read / ${tokens.cacheWrite} written · $${costOf(tokens).toFixed(5)} · stop: ${response.stop_reason}`,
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
