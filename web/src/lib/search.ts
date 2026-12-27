import type { SearchHit } from '../api/types'

/** Cuts a sentence into found and other parts. */
export function parts(text: string, marks: [number, number][]): { text: string; found: boolean }[] {
  const out: { text: string; found: boolean }[] = []
  let at = 0
  for (const [from, to] of marks) {
    if (from > at) out.push({ text: text.slice(at, from), found: false })
    out.push({ text: text.slice(from, to), found: true })
    at = to
  }
  if (at < text.length) out.push({ text: text.slice(at), found: false })
  return out
}

/** By recording, in the order in which each one appears first. */
export function byRecording(hits: SearchHit[]): { recording: string; first: SearchHit; hits: SearchHit[] }[] {
  const groups = Map.groupBy(hits, (h) => h.recording)
  return [...groups].map(([recording, hits]) => ({ recording, first: hits[0]!, hits: hits.toSorted((a, b) => a.start - b.start) }))
}
