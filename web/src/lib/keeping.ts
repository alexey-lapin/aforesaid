import type { Recording } from '../api/types'

const DAY = 86_400_000

export type Sound = 'originals' | 'merged'

/** How many recordings lose this sound with this setting. The app decides the same way, see Store.dueSound. */
export function losingSound(recordings: Recording[], sound: Sound, days: number, now = Date.now()): number {
  if (days === 0) return 0
  const isHere = (r: Recording) =>
    !r.audioDeletedAt && (sound === 'originals' ? !r.originalsDeletedAt && !r.keepOriginals : !r.keepMerged)
  return recordings.filter(
    (r) => r.transcript?.state === 'done' && isHere(r) && now - Date.parse(r.endedAt ?? r.startedAt) >= days * DAY
  ).length
}

export function keepingLabel(days: number): string {
  if (days === 0) return 'For good'
  if (days === 365) return '1 year'
  return days === 1 ? '1 day' : `${days} days`
}

/** What happens to one kind of sound, in words. `goesAt` comes from the app. */
export function keepingText(sound: Sound, recording: Recording, goesAt: string | undefined, hasGoodTranscript: boolean, now = Date.now()): string {
  const by = new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'long', year: 'numeric' })
  const gone = recording.audioDeletedAt ?? (sound === 'originals' ? recording.originalsDeletedAt : undefined)
  if (gone) return `Deleted on ${by.format(Date.parse((sound === 'originals' ? recording.originalsDeletedAt : undefined) ?? gone))}`
  if (!goesAt) return sound === 'merged' && recording.keepOriginals && !recording.keepMerged ? 'Stays as long as the originals' : 'Kept for good'
  if (!hasGoodTranscript) return 'Stays until there is a complete transcript'
  return Date.parse(goesAt) <= now ? 'Old enough to go. Deleted in about a day' : `Deleted after ${by.format(Date.parse(goesAt))}`
}
