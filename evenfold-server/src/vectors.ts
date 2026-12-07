// Multilingual embeddings for "How Europe sees it": Workers AI's bge-m3 model turns a headline in
// any language into 1024 "meaning" numbers, so "Szef CIA: Putin…" (Polish) and "CIA chief says
// Putin…" (English) come out close together.
//
// Thousands of headlines are compared, so each one is saved compactly: every number is squeezed
// into one byte (-127…127), about 1.4 KB per headline instead of 7 KB. That changes the similarity
// scores by less than 0.01, which is plenty for finding candidates.

const model = "@cf/baai/bge-m3";
/** bge-m3 times out on large batches, so headlines are sent 25 at a time. */
const batchSize = 25;

/** Embeddings for these texts, or `null` for any batch Workers AI couldn't do. */
export async function embedMultilingual(ai: Ai | undefined, texts: string[]): Promise<Array<number[] | null>> {
  const vectors: Array<number[] | null> = [];
  for (let start = 0; start < texts.length; start += batchSize) {
    const batch = texts.slice(start, start + batchSize);
    try {
      if (!ai) throw new Error("Workers AI isn't set up");
      const result = (await ai.run(model, { text: batch })) as { data?: number[][] };
      if (result.data?.length !== batch.length) throw new Error("wrong number of embeddings");
      vectors.push(...result.data);
    } catch (error) {
      console.error(`[Europe] multilingual embeddings failed for ${batch.length} headlines: ${error instanceof Error ? error.message : error}`);
      vectors.push(...batch.map(() => null));
    }
  }
  return vectors;
}

/** Squeezes an embedding into one byte per number, written as base64 text for the database. */
export function packVector(vector: number[]): string {
  const largest = Math.max(...vector.map(Math.abs)) || 1;
  const bytes = new Int8Array(vector.map((value) => Math.round((value / largest) * 127)));
  let text = "";
  for (const byte of new Uint8Array(bytes.buffer)) text += String.fromCharCode(byte);
  return btoa(text);
}

/** Reads a packed embedding back (its overall size is lost, which doesn't matter for similarity). */
export function unpackVector(text: string): Int8Array {
  const raw = atob(text);
  const bytes = new Uint8Array(raw.length);
  for (let index = 0; index < raw.length; index++) bytes[index] = raw.charCodeAt(index);
  return new Int8Array(bytes.buffer);
}

/** How alike two embeddings are in meaning (cosine similarity, 1 = identical). Works on packed ones too. */
export function similarityOf(a: ArrayLike<number>, b: ArrayLike<number>): number {
  let dot = 0;
  let lengthA = 0;
  let lengthB = 0;
  for (let index = 0; index < a.length; index++) {
    dot += a[index] * b[index];
    lengthA += a[index] * a[index];
    lengthB += b[index] * b[index];
  }
  return dot / Math.sqrt(lengthA * lengthB || 1);
}
