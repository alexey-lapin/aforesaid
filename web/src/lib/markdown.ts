/** The little Markdown that a summary needs. Everything else stays plain text, because a program wrote it that had read what strangers
 *  said: no HTML, no pictures and no links. */
export interface Piece {
  text: string
  bold?: boolean
  /** Seconds from the start. The text is then a time to jump to. */
  time?: number
}
export type Block =
  | { kind: 'heading' | 'paragraph'; pieces: Piece[] }
  | { kind: 'list'; ordered: boolean; items: Piece[][] }

const TIMES = /(\*\*.+?\*\*|\[\d{1,2}(?::\d{2}){1,2}(?:\s*[,;–-]\s*\d{1,2}(?::\d{2}){1,2})*\])/

function pieces(text: string): Piece[] {
  return text.split(TIMES).filter(Boolean).flatMap((part): Piece[] => {
    if (part.startsWith('**') && part.endsWith('**') && part.length > 4) return [{ text: part.slice(2, -2), bold: true }]
    if (!/^\[\d/.test(part) || !part.endsWith(']')) return [{ text: part }]
    return part.slice(1, -1).split(/\s*[,;–-]\s*/).map((time) => ({ text: time, time: time.split(':').reduce((sum, n) => sum * 60 + Number(n), 0) }))
  })
}

export function blocks(markdown: string): Block[] {
  const out: Block[] = []
  /** Whether the next line still belongs to the last block. */
  let open = false
  for (const line of markdown.split('\n').map((l) => l.trim())) {
    const last = out.at(-1)
    const heading = /^#{1,6}\s+(.+)/.exec(line)
    const item = /^(?:([-*+])|\d+[.)])\s+(?:\[( |x)\]\s+)?(.+)/i.exec(line)
    if (!line) open = false
    else if (heading) {
      out.push({ kind: 'heading', pieces: pieces(heading[1]!.replaceAll('**', '')) })
      open = false
    } else if (item) {
      const ordered = item[1] === undefined
      if (last?.kind === 'list' && last.ordered === ordered) last.items.push(pieces(item[3]!))
      else out.push({ kind: 'list', ordered, items: [pieces(item[3]!)] })
      open = true
    } else if (open && last?.kind === 'list') last.items.at(-1)!.push({ text: ' ' }, ...pieces(line))
    else if (open && last?.kind === 'paragraph') last.pieces.push({ text: ' ' }, ...pieces(line))
    else {
      out.push({ kind: 'paragraph', pieces: pieces(line) })
      open = true
    }
  }
  return out
}
