/** A zone from an older or damaged recording may be unknown here. Its time is then shown as UTC, and the list still works. */
function known(timeZone?: string): string | undefined {
  try {
    new Intl.DateTimeFormat('en-GB', { timeZone })
    return timeZone
  } catch {
    return 'UTC'
  }
}

/** 754 → 12:34, 3754 → 1:02:34 */
export function clock(seconds: number): string {
  const s = Math.max(0, Math.floor(seconds))
  const minutes = Math.floor(s / 60) % 60
  const rest = String(s % 60).padStart(2, '0')
  return s >= 3600 ? `${Math.floor(s / 3600)}:${String(minutes).padStart(2, '0')}:${rest}` : `${minutes}:${rest}`
}

/** The time of day where the call took place, some seconds after it began. */
export function timeOfDay(startedAt: string, timeZone: string, after = 0, seconds = true): string {
  const zone = known(timeZone)
  const text = new Intl.DateTimeFormat('en-GB', { timeZone: zone, hour: '2-digit', minute: '2-digit', second: seconds ? '2-digit' : undefined }).format(
    Date.parse(startedAt) + after * 1000
  )
  return zone === timeZone ? text : `${text} UTC`
}

function dayKey(date: number, timeZone?: string) {
  return new Intl.DateTimeFormat('en-CA', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' }).format(date)
}

export function day(startedAt: string, timeZone: string, now = Date.now()): string {
  const date = Date.parse(startedAt)
  const zone = known(timeZone)
  const key = dayKey(date, zone)
  const yesterday = new Date(now)
  yesterday.setDate(yesterday.getDate() - 1) // a day can have 23 or 25 hours
  if (key === dayKey(now)) return 'Today'
  if (key === dayKey(yesterday.getTime())) return 'Yesterday'
  const sameYear = key.slice(0, 4) === dayKey(now).slice(0, 4)
  return new Intl.DateTimeFormat('en-GB', { timeZone: zone, weekday: 'long', day: 'numeric', month: 'long', year: sameYear ? undefined : 'numeric' }).format(date)
}

/** 9 March 2026, where the call took place. */
export function dayText(at: string, timeZone: string): string {
  return new Intl.DateTimeFormat('en-GB', { timeZone: known(timeZone), day: 'numeric', month: 'long', year: 'numeric' }).format(Date.parse(at))
}

export function duration(from: string, to: string | undefined): string | undefined {
  return to && clock((Date.parse(to) - Date.parse(from)) / 1000)
}
