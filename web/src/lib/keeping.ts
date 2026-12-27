import type { Recording } from '../api/types'

const DAY = 86_400_000

/** How many recordings lose their sound with this setting. The app decides the same way, see Store.soundIsDue. */
export function losingSound(recordings: Recording[], days: number, now = Date.now()): number {
  if (days === 0) return 0
  return recordings.filter(
    (r) => r.transcript?.state === 'done' && !r.audioDeletedAt && now - Date.parse(r.endedAt ?? r.startedAt) >= days * DAY
  ).length
}

export function keepingLabel(days: number): string {
  if (days === 0) return 'For good'
  if (days === 365) return '1 year'
  return days === 1 ? '1 day' : `${days} days`
}
