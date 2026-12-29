import type { Recording } from '../api/types'
import { dayKey, hourOfDay, timeOfDay } from './time'

/** The height of an hour, and of the shortest block: its title must still fit. In pixels. */
export const HOUR = 44
const LEAST = 18

export interface Day { key: string; date: Date; isToday: boolean }
export interface Block { id: string; title: string; time: string; top: number; height: number; /** Calls too close to each other share the width. */ lane: number; lanes: number; state: 'recording' | 'failed' | 'fine' }

/** Seven days up to today, or up to a day some weeks ago. Below zero they are ahead: it can be tomorrow already where a call took place. */
export function sevenDays(weeksAgo: number, now: Date): Day[] {
  return Array.from({ length: 7 }, (_, i) => {
    const date = new Date(now)
    date.setDate(date.getDate() - weeksAgo * 7 - 6 + i)
    const key = dayKey(date.getTime())
    return { key, date, isToday: key === dayKey(now.getTime()) }
  })
}

/** The recordings of these days by day, each at the time of day it had where it took place. Shows nine to six, and more if there is more. */
export function week(recordings: Recording[], days: Day[], now: Date): { first: number; last: number; blocks: Record<string, Block[]> } {
  // Two days more, because a day begins earlier or later elsewhere. The rest of a long list is not worth a closer look.
  const from = days[0]!.date.getTime() - 2 * 86_400_000, to = days.at(-1)!.date.getTime() + 2 * 86_400_000
  const shown = recordings
    .filter((r) => { const at = Date.parse(r.startedAt); return at > from && at < to && r.state !== 'discarding' })
    .map((r) => {
      const start = hourOfDay(r.startedAt, r.timeZone)
      const day = dayKey(Date.parse(r.startedAt), r.timeZone)
      const until = r.endedAt ?? (r.state === 'recording' ? now.toISOString() : r.startedAt)
      // By the clock on the wall, which may have been changed during the call.
      const end = dayKey(Date.parse(until), r.timeZone) > day ? 24 : Math.max(start, hourOfDay(until, r.timeZone))
      return { r, day, start, end }
    })
    .filter((c) => days.some((d) => d.key === c.day))
    .sort((a, b) => a.start - b.start)
  const first = Math.floor(Math.min(9, ...shown.map((c) => c.start)))
  const last = Math.ceil(Math.max(18, ...shown.map((c) => c.end)))
  const blocks: Record<string, Block[]> = Object.fromEntries(days.map((d) => [d.key, []]))
  const bottom = (last - first) * HOUR
  for (const { r, day, start, end } of shown) {
    const height = Math.max((end - start) * HOUR, LEAST)
    blocks[day]!.push({
      id: r.id, title: r.title, time: timeOfDay(r.startedAt, r.timeZone, 0, false), top: Math.min((start - first) * HOUR, bottom - height), height, lane: 0, lanes: 1,
      state: r.state === 'recording' ? 'recording' : r.transcript?.state === 'failed' ? 'failed' : 'fine'
    })
  }
  for (const day of Object.values(blocks)) share(day)
  return { first, last, blocks }
}

/** Puts blocks that would cover each other side by side. They come in the order of their start. */
function share(blocks: Block[]) {
  let group: Block[] = []
  let ends: number[] = []
  const close = () => { for (const b of group) b.lanes = ends.length }
  for (const b of blocks) {
    if (ends.every((end) => end <= b.top)) {
      close()
      group = []
      ends = []
    }
    const free = ends.findIndex((end) => end <= b.top)
    b.lane = free < 0 ? ends.length : free
    ends[b.lane] = b.top + b.height
    group.push(b)
  }
  close()
}
