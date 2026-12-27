import type { Line } from '../api/types'
import type { Speakers } from './people'

/** What one person said without a longer break or anyone in between: one bubble. */
export interface Turn {
  id: number
  speaker?: string
  mine: boolean
  start: number
  end: number
  /** Several people spoke at once, so the speaker is partly a guess. */
  unsure: boolean
  echo: boolean
  lines: Line[]
}

const BREAK = 30
/** A bubble longer than this is hard to read, and its time says little. */
const LONGEST = 90

export function turns(lines: Line[]): Turn[] {
  const out: Turn[] = []
  for (const line of lines) {
    const echo = line.flags?.includes('echo') ?? false
    const unsure = line.flags?.some((f) => f === 'overlap' || f === 'far') ?? false
    const last = out.at(-1)
    if (
      last && last.speaker === line.speaker && last.mine === (line.track === 'mic') && last.echo === echo &&
      last.unsure === unsure && line.start - last.end < BREAK && line.end - last.start < LONGEST
    ) {
      last.lines.push(line)
      last.end = Math.max(last.end, line.end)
    } else {
      out.push({ id: line.id, speaker: line.speaker, mine: line.track === 'mic', start: line.start, end: line.end, unsure, echo, lines: [line] })
    }
  }
  return out
}

/** The line being said at this moment, or the last one before it. Lines are in order of their start. */
export function lineAt(lines: Line[], time: number): Line | undefined {
  let low = 0
  let high = lines.length
  while (low < high) {
    const middle = (low + high) >> 1
    if (lines[middle]!.start <= time) low = middle + 1
    else high = middle
  }
  return lines[low - 1]
}

/** Who spoke for how long, in the order of speaking. An echo of the others is not counted as yours. One person can have two numbers. */
export function talkTimes(lines: Line[], speakers: Speakers = {}): { speaker?: string; seconds: number }[] {
  const people = new Map<string | undefined, { speaker?: string; seconds: number }>()
  for (const line of lines) {
    if (line.flags?.includes('echo')) continue
    const who = line.speaker ? speakers[line.speaker] : undefined
    const key = who && who.source !== 'suggested' ? who.person : line.speaker
    const entry = people.get(key) ?? { speaker: line.speaker, seconds: 0 }
    entry.seconds += line.end - line.start
    people.set(key, entry)
  }
  return [...people.values()]
}

export function voiceColor(speaker?: string): string {
  if (!speaker) return 'var(--voice-unknown)'
  if (speaker === 'you') return 'var(--voice-you)'
  return `var(--voice-${((Number(speaker.slice(1)) - 1) % 6) + 1})`
}
