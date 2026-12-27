/** What the app answers. The same shapes as in Sources/AforesaidCore. */
export type TranscriptState = 'queued' | 'running' | 'done' | 'failed' | 'cancelled'

export interface Recording {
  id: string
  title: string
  app: string
  startedAt: string
  endedAt?: string
  timeZone: string
  state: 'recording' | 'recorded' | 'interrupted' | 'discarding'
  warnings: string[]
  incomplete?: boolean
  transcript?: { state: TranscriptState; revision?: number; problem?: string }
}

export interface Line {
  id: number
  track: 'mic' | 'remote'
  speaker?: string
  start: number
  end: number
  text: string
  flags?: ('overlap' | 'echo')[]
}

export interface Transcript {
  recording: string
  revision: number
  duration: number
  partial: boolean
  warnings: string[]
  lines: Line[]
}

export interface Status {
  state: 'waiting' | 'off' | 'starting' | 'recording' | 'paused'
  automatic: boolean
  suspendedUntil?: string
  apps: { id: string; name: string; automatic: boolean; inCall: boolean }[]
  recording?: Recording
  work: { models: 'missing' | 'downloading' | 'ready'; recording?: string; progress?: number; queued: string[]; problem?: string }
  problems: string[]
  /** Another number means that some recording was changed, added or deleted. */
  changes: number
}
