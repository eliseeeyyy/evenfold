// Headline embeddings ("meaning" numbers) from Workers AI, for grouping (see group.ts).
//
// Each story's headline is sent to the model once; the result is saved with the story and
// reused on every later run. That keeps it very cheap: about $0.02 per million words' worth
// of tokens, and only new headlines are sent.

/** Workers AI's small English embedding model: 384 numbers per text. */
const embeddingModel = "@cf/baai/bge-small-en-v1.5";
/** Headlines sent in one request. */
const batchSize = 100;

/**
 * Makes embeddings for the stories that don't have one yet, saves them, and fills them in.
 * If Workers AI fails, the stories keep `null` (grouping then uses key words only).
 */
export async function addEmbeddings(
  ai: Ai | undefined,
  db: D1Database,
  stories: Array<{ id: string; title: string; embedding: number[] | null }>,
): Promise<void> {
  const missing = stories.filter((story) => !story.embedding);
  if (!ai || missing.length === 0) return;
  const save = db.prepare("UPDATE stories SET embedding = ? WHERE id = ?");
  for (let start = 0; start < missing.length; start += batchSize) {
    const batch = missing.slice(start, start + batchSize);
    try {
      const result = (await ai.run(embeddingModel, { text: batch.map((story) => story.title) })) as { data?: number[][] };
      const vectors = result.data ?? [];
      if (vectors.length !== batch.length) throw new Error(`got ${vectors.length} embeddings for ${batch.length} headlines`);
      batch.forEach((story, index) => (story.embedding = vectors[index]));
      // Saved rounded to 4 decimals, which is plenty for comparing and keeps the database small.
      await db.batch(batch.map((story) => save.bind(JSON.stringify(story.embedding!.map((value) => Math.round(value * 1e4) / 1e4)), story.id)));
    } catch (error) {
      console.error(`[Embed] Workers AI failed, grouping these by key words only: ${error instanceof Error ? error.message : error}`);
      return;
    }
  }
  console.log(`[Embed] ${missing.length} new headlines embedded`);
}
