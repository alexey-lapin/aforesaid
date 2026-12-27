import { describe, expect, it } from 'vitest'
import { blocks } from '../src/lib/markdown'

describe('markdown of a summary', () => {
  it('knows headings, lists, bold and times', () => {
    const all = blocks('The build is **green** [0:00:02].\nMore of it.\n\n## Next steps\n- **Tom**: check it [0:01:09, 1:00:31]\n  tomorrow\n- [ ] Call\n1. One')
    expect(all.map((b) => b.kind)).toEqual(['paragraph', 'heading', 'list', 'list'])
    expect(all[0]).toEqual({ kind: 'paragraph', pieces: [{ text: 'The build is ' }, { text: 'green', bold: true }, { text: ' ' }, { text: '0:00:02', time: 2 }, { text: '.' }, { text: ' ' }, { text: 'More of it.' }] })
    const list = all[2]!
    expect(list.kind === 'list' && list.items.map((i) => i.map((p) => p.time ?? p.text))).toEqual([['Tom', ': check it ', 69, 3631, ' ', 'tomorrow'], ['Call']])
  })
  it('leaves everything else as text', () => {
    const text = '<img src=x onerror=alert(1)> [here](https://example.com) ![](https://example.com/x.png) [1]'
    expect(blocks(text)).toEqual([{ kind: 'paragraph', pieces: [{ text }] }])
  })
})
