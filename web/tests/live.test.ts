import { describe, expect, it } from 'vitest'
import { events } from '../src/api/events'
import type { LiveSegment } from '../src/api/types'
import { liveLines, place, stillTrue } from '../src/lib/live'

const stream = (...parts: Uint8Array[]) => new ReadableStream<Uint8Array>({ start(c) { parts.forEach((p) => c.enqueue(p)); c.close() } })

describe('events', () => {
  it('puts together what arrives in pieces, also inside a letter', async () => {
    const bytes = new TextEncoder().encode(':\n\nevent: all\ndata: {"a":"Привет"}\n\nevent: end\ndata: {}\n\nevent: cut')
    const found = []
    for await (const e of events(stream(...Array.from(bytes, (b) => Uint8Array.of(b))))) found.push(e)
    expect(found).toEqual([{ name: 'all', data: '{"a":"Привет"}' }, { name: 'end', data: '{}' }])
  })
})

describe('live text', () => {
  const segment = (id: string, start: number, text: string, state: LiveSegment['state'] = 'done'): LiveSegment =>
    ({ id, track: 'mic', state, lines: text ? [{ id: start, track: 'mic', start, end: start + 1, text }] : [] })
  it('drops the translation of a sentence that says something else now', () => {
    const known = { 1: { to: 'ru', text: 'Да' }, 5: { to: 'ru', text: 'Нет' } }
    expect(stillTrue(known, segment('a', 1, 'Yes'), segment('a', 1, 'Yes'))).toBe(known)
    expect(stillTrue(known, segment('a', 1, 'Yes'), segment('a', 1, 'Yeast'))).toEqual({ 5: known[5] })
  })
  it('replaces a segment, keeps the order of time, and takes back what was no speech', () => {
    let all = place([], segment('b', 5, 'later'))
    all = place(all, segment('a', 1, 'hel', 'speaking'))
    expect(liveLines(all).map((l) => [l.text, l.speaking])).toEqual([['hel', true], ['later', undefined]])
    all = place(all, segment('a', 1, 'hello'))
    expect(liveLines(all).map((l) => l.text)).toEqual(['hello', 'later'])
    expect(place(all, segment('b', 5, '')).map((s) => s.id)).toEqual(['a'])
  })
})
