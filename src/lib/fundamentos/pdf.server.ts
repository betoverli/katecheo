/** Download a lesson PDF and extract text per page (unpdf = serverless pdf.js build). */
import { extractText, getDocumentProxy } from "unpdf";

export async function fetchPdfPages(url: string, fetchImpl: typeof fetch = fetch): Promise<{ pages: string[]; bytes: number }> {
  const res = await fetchImpl(url);
  if (!res.ok) throw new Error(`pdf ${res.status}`);
  const buf = new Uint8Array(await res.arrayBuffer());
  const pdf = await getDocumentProxy(buf);
  const { text } = await extractText(pdf, { mergePages: false });
  return { pages: Array.isArray(text) ? text : [String(text)], bytes: buf.byteLength };
}
