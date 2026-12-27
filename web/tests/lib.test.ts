import { describe, expect, it } from 'vitest'
import type { Line, Recording } from '../src/api/types'
import { keepingLabel, losing, planText } from '../src/lib/keeping'
import { size } from '../src/lib/size'
import { clock, day, duration, timeOfDay } from '../src/lib/time'
import { speakerName, suggestedName } from '../src/lib/people'
import { lineAt, talkTimes, turns, voiceColor } from '../src/lib/turns'

const line = (id: number, speaker: string | undefined, start: number, end: number, more: Partial<Line> = {}): Line => ({
  id, speaker, start, end, track: speaker === 'you' ? 'mic' : 'remote', text: `line ${id}`, ...more
})

describe('turns', () => {
  it('puts what one person says into one bubble', () => {
    const all = turns([line(1, 'you', 0, 2), line(2, 'you', 3, 5), line(3, 's1', 6, 8), line(4, 'you', 9, 10)])
    expect(all.map((t) => [t.speaker, t.lines.length, t.start, t.end])).toEqual([['you', 2, 0, 5], ['s1', 1, 6, 8], ['you', 1, 9, 10]])
  })
  it('begins a new bubble after a long silence, and in a long speech', () => {
    expect(turns([line(1, 's1', 0, 2), line(2, 's1', 32, 33)])).toHaveLength(2)
    expect(turns(Array.from({ length: 20 }, (_, i) => line(i, 's1', i * 10, i * 10 + 9)))).toHaveLength(3)
  })
  it('keeps doubtful lines apart', () => {
    const all = turns([line(1, 's1', 0, 1), line(2, 's1', 1, 2, { flags: ['overlap'] }), line(3, 'you', 2, 3, { flags: ['echo'] })])
    expect(all.map((t) => [t.unsure, t.echo])).toEqual([[false, false], [true, false], [false, true]])
  })
})

describe('lineAt', () => {
  const lines = [line(1, 'you', 1, 2), line(2, 's1', 5, 6)]
  it('finds the line that is being said, or was said last', () => {
    expect([0, 1, 3, 5, 99].map((t) => lineAt(lines, t)?.id)).toEqual([undefined, 1, 1, 2, 2])
    expect(lineAt([], 1)).toBeUndefined()
  })
})

describe('names and colours', () => {
  it('knows you, numbered speakers and nobody', () => {
    expect(['you', 's2', undefined].map((s) => speakerName(s))).toEqual(['You', 'Speaker 2', 'Unknown'])
    const speakers = { s1: { person: 'a', name: 'Tom', source: 'carried' }, s2: { person: 'b', name: 'Ann', source: 'suggested' }, s3: { person: 'c', source: 'confirmed' } } as const
    expect(['s1', 's2', 's3', 's4'].map((s) => speakerName(s, speakers))).toEqual(['Tom', 'Speaker 2', 'Speaker 3', 'Speaker 4'])
    expect(['s1', 's2', 's3'].map((s) => suggestedName(s, speakers))).toEqual([undefined, 'Ann', undefined])
    expect(['s1', 's6', 's7'].map(voiceColor)).toEqual(['var(--voice-1)', 'var(--voice-6)', 'var(--voice-1)'])
  })
})

describe('keeping sound', () => {
  const now = Date.parse('2026-03-31T00:00:00Z')
  const recording = (more: Partial<Recording>) => ({ endedAt: '2026-03-01T00:00:00Z', ...more }) as Recording
  const forGood = { originals: 0, merged: 0 }
  const count = (r: Partial<Recording>, originals: number, merged: number) => losing([recording(r)], forGood, { originals, merged }, now)
  it('counts only sound that is old and still there', () => {
    expect(count({}, 7, 30)).toBe(1)
    expect(count({}, 31, 7)).toBe(0)
    expect(count({ audioDeletedAt: '2026-03-20T00:00:00Z' }, 7, 7)).toBe(0)
    expect(count({ endedAt: undefined }, 7, 7)).toBe(0)
  })
  it('knows that the merged sound never goes before the originals', () => {
    expect(count({ keepOriginals: true }, 7, 7)).toBe(0)
    expect(count({}, 0, 7)).toBe(0)
    expect(count({ originalsDeletedAt: '2026-03-09T00:00:00Z' }, 0, 7)).toBe(1)
  })
  it('counts each recording once, and only what the change adds', () => {
    const all = [recording({ endedAt: '2026-03-11T00:00:00Z' }), recording({ endedAt: '2026-01-01T00:00:00Z', originalsDeletedAt: '2026-02-01T00:00:00Z' })]
    expect(losing(all, { originals: 30, merged: 45 }, { originals: 15, merged: 45 }, now)).toBe(1) // the other is old enough already
    expect(losing(all, { originals: 30, merged: 0 }, { originals: 15, merged: 45 }, now)).toBe(2)
    expect(losing([recording({})], forGood, { originals: 7, merged: 7 }, now)).toBe(1)
  })
  it('is said in words', () => {
    expect([0, 1, 30, 365].map(keepingLabel)).toEqual(['For good', '1 day', '30 days', '1 year'])
    expect(planText({ state: 'until', at: '2026-04-01T23:30:00Z' }, 'Europe/Berlin')).toBe('Stays until 2 April 2026 at least')
    expect(planText({ state: 'deleted', at: '2026-04-01T12:00:00Z' }, 'UTC')).toBe('Deleted on 1 April 2026')
  })
})

describe('highlights', () => {
  it('count how long everybody spoke, without your echo of the others', () => {
    const line = (speaker: string | undefined, start: number, end: number, flags?: 'echo'[]) => ({ speaker, start, end, flags }) as Line
    expect(talkTimes([line('s1', 0, 4), line('you', 4, 5), line('you', 1, 4, ['echo']), line('s1', 6, 7), line(undefined, 7, 8)]))
      .toEqual([{ speaker: 's1', seconds: 5 }, { speaker: 'you', seconds: 1 }, { speaker: undefined, seconds: 1 }])
  })
})

describe('size', () => {
  it('counts like the Finder', () => {
    expect([0, 999, 1000, 486273806, 999_600_000, 184_300_000_000, 5_250_000_000].map(size))
      .toEqual(['0 bytes', '999 bytes', '1 kB', '486 MB', '1.0 GB', '184 GB', '5.3 GB'])
  })
})

describe('time', () => {
  it('writes places in a recording', () => {
    expect([0, 61.9, 3754, -1].map(clock)).toEqual(['0:00', '1:01', '1:02:34', '0:00'])
    expect(duration('2026-01-01T10:00:00Z', '2026-01-01T10:01:30.5Z')).toBe('1:30')
    expect(duration('2026-01-01T10:00:00Z', undefined)).toBeUndefined()
  })
  it('uses the time zone of the call', () => {
    expect(timeOfDay('2026-01-01T23:30:00Z', 'Europe/Berlin', 65)).toBe('00:31:05')
  })
  it('survives a time zone that does not exist', () => {
    expect(timeOfDay('2026-01-01T23:30:00Z', 'Mars/Base')).toBe('23:30:00 UTC')
    expect(day('2020-01-01T23:30:00Z', 'Mars/Base')).toContain('2020')
  })
  it('names the day', () => {
    const now = new Date(2026, 5, 15, 12).getTime()
    const zone = Intl.DateTimeFormat().resolvedOptions().timeZone
    const at = (d: number, y = 2026) => day(new Date(y, 5, d, 9).toISOString(), zone, now)
    expect([at(15), at(14)]).toEqual(['Today', 'Yesterday'])
    expect(at(10)).toMatch(/^Wednesday,? 10 June$/)
    expect(at(10, 2025)).toContain('2025')
  })
})
