import { describe, expect, it } from 'vitest'
import type { Recording } from '../src/api/types'
import { hourOfDay, lengthText } from '../src/lib/time'
import { HOUR, sevenDays, week } from '../src/lib/week'

const now = new Date(2026, 2, 5, 15, 0)
const zone = Intl.DateTimeFormat().resolvedOptions().timeZone
/** On a day of March, for so many minutes. */
const call = (id: string, day: number, hour: number, minute: number, length: number, more: Partial<Recording> = {}): Recording => {
  const start = new Date(2026, 2, day, hour, minute).getTime()
  return { id, title: id, app: 'teams', startedAt: new Date(start).toISOString(), endedAt: new Date(start + length * 60_000).toISOString(), timeZone: zone, state: 'recorded', warnings: [], ...more }
}
const show = (recordings: Recording[], weeksAgo = 0) => week(recordings, sevenDays(weeksAgo, now), now)

describe('seven days', () => {
  it('end today, or some weeks before', () => {
    expect(sevenDays(0, now).map((d) => d.key)).toEqual(['2026-02-27', '2026-02-28', '2026-03-01', '2026-03-02', '2026-03-03', '2026-03-04', '2026-03-05'])
    expect(sevenDays(0, now).map((d) => d.isToday)).toEqual([false, false, false, false, false, false, true])
    expect(sevenDays(1, now).at(-1)).toMatchObject({ key: '2026-02-26', isToday: false })
  })
  it('hold only their own recordings, at the right height', () => {
    const { first, last, blocks } = show([call('a', 5, 10, 30, 60), call('old', 1, 9, 0, 30), call('older', -20, 9, 0, 30)])
    expect([first, last]).toEqual([9, 18])
    expect(blocks['2026-03-05']).toMatchObject([{ id: 'a', top: 1.5 * HOUR, height: HOUR, state: 'fine' }])
    expect(Object.values(blocks).flat().map((b) => b.id)).toEqual(['old', 'a'])
  })
  it('grow for early and late calls, but not over midnight', () => {
    const { first, last, blocks } = show([call('early', 4, 6, 45, 15), call('late', 4, 23, 0, 120)])
    expect([first, last]).toEqual([6, 24])
    expect(blocks['2026-03-04']![1]!.height).toBe(HOUR)
  })
  it('keep short calls readable, at their time and side by side', () => {
    const blocks = show([call('a', 5, 10, 0, 2), call('b', 5, 10, 6, 2), call('c', 5, 10, 30, 2), call('d', 5, 14, 0, 30)]).blocks['2026-03-05']!
    expect(blocks.map((b) => [Math.round((b.top / HOUR) * 100) / 100, b.lane, b.lanes])).toEqual([[1, 0, 2], [1.1, 1, 2], [1.5, 0, 2], [5, 0, 1]])
    expect(blocks[0]!.height).toBeGreaterThanOrEqual(18)
  })
  it('hold a call just before midnight', () => {
    const { first, last, blocks } = show([call('late', 4, 23, 59, 1)])
    const [late] = blocks['2026-03-04']!
    expect(late!.top + late!.height).toBe((last - first) * HOUR)
  })
  it('follow the clock on the wall when it is changed during a call', () => {
    const at = (startedAt: string, endedAt: string) => {
      const day = new Date(startedAt)
      return week([call('x', 1, 1, 0, 1, { startedAt, endedAt, timeZone: 'America/New_York' })], sevenDays(0, day), day)
    }
    const spring = Object.values(at('2026-03-08T06:30:00Z', '2026-03-08T07:30:00Z').blocks).flat()[0]!
    expect([spring.top, spring.height]).toEqual([0.5 * HOUR, 2 * HOUR])
    expect(Object.values(at('2026-11-01T05:30:00Z', '2026-11-01T06:30:00Z').blocks).flat()[0]!.height).toBe(18)
  })
  it('can look ahead, and stand a zone this browser does not know', () => {
    const later = call('x', 6, 12, 0, 30, { timeZone: 'GMT+0530' })
    expect(Object.values(show([later]).blocks).flat()).toEqual([])
    expect(Object.values(show([later], -1).blocks).flat()).toHaveLength(1)
  })
  it('show what is running up to now, and what has failed', () => {
    const blocks = show([
      call('now', 5, 14, 0, 0, { state: 'recording', endedAt: undefined }), call('bad', 4, 10, 0, 60, { transcript: { state: 'failed' } }),
      call('gone', 4, 12, 0, 60, { state: 'discarding' })
    ]).blocks
    expect(blocks['2026-03-05']).toMatchObject([{ state: 'recording', height: HOUR }])
    expect(blocks['2026-03-04']).toMatchObject([{ id: 'bad', state: 'failed' }])
  })
})

describe('time', () => {
  it('is the one where the call took place', () => {
    expect(hourOfDay('2026-03-02T09:30:00Z', 'Europe/Berlin')).toBe(10.5)
    expect(hourOfDay('2026-03-02T23:00:00Z', 'Europe/Berlin')).toBe(0)
  })
  it('is said in words', () => {
    const text = (minutes: number) => lengthText('2026-03-02T09:00:00Z', new Date(Date.parse('2026-03-02T09:00:00Z') + minutes * 60_000).toISOString())
    expect([0, 1, 42, 60, 135].map(text)).toEqual(['1 minute', '1 minute', '42 minutes', '1 hour', '2 hours 15 minutes'])
  })
})
