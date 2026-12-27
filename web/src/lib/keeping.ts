import type { Keeping, Recording, SoundPlan } from '../api/types'
import { dayText } from './time'

const DAY = 86_400_000

export type Sound = 'originals' | 'merged'

/** Whether this recording is old enough to lose this sound with these periods. Only by age: the app also looks at the transcript. */
function isOldEnough(r: Recording, sound: Sound, keeping: Keeping, now: number): boolean {
  if (!r.endedAt || r.audioDeletedAt) return false
  const age = now - Date.parse(r.endedAt)
  const originalsGo = !r.keepOriginals && keeping.originals > 0 && age >= keeping.originals * DAY
  if (sound === 'originals') return !r.originalsDeletedAt && originalsGo
  return !r.keepMerged && keeping.merged > 0 && age >= keeping.merged * DAY && (Boolean(r.originalsDeletedAt) || originalsGo)
}
/** How many recordings could lose some sound that they keep now, if the periods are changed. A shorter time for the originals can also let
 *  the merged sound go, because that never goes first. */
export function losing(recordings: Recording[], before: Keeping, after: Keeping, now: number): number {
  return recordings.filter((r) =>
    (['originals', 'merged'] as const).some((s) => isOldEnough(r, s, after, now) && !isOldEnough(r, s, before, now))).length
}

/** The most days that the app takes. */
export const LONGEST = 3650
/** An empty field of numbers holds a text. */
export const isPeriod = (days: unknown): days is number => Number.isInteger(days) && Number(days) >= 1 && Number(days) <= LONGEST

export function keepingLabel(days: number): string {
  if (days === 0) return 'For good'
  if (days === 365) return '1 year'
  return days === 1 ? '1 day' : `${days} days`
}

export function planText(plan: SoundPlan, timeZone: string): string {
  const date = plan.at ? dayText(plan.at, timeZone) : ''
  switch (plan.state) {
    case 'recording': return 'Still being recorded'
    case 'kept': return 'Kept for good'
    case 'withOriginals': return 'Stays as long as the originals'
    case 'needsTranscript': return 'Stays until there is a complete transcript'
    case 'until': return `Stays until ${date} at least`
    case 'due': return 'Old enough to go. Deleting it takes at least a day, and not before everything was checked'
    case 'deleted': return `Deleted on ${date}`
  }
}
