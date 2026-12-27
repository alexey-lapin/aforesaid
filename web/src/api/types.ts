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
  /** The sound is gone, the transcript stays. */
  audioDeletedAt?: string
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
  /** Only in live text: still being said, so the words can change. */
  speaking?: boolean
}

/** What was said between two pauses. Sent again whenever it changes. */
export interface LiveSegment {
  id: string
  track: 'mic' | 'remote'
  state: 'speaking' | 'naming' | 'done'
  lines: Line[]
}
export interface LiveText {
  segments: LiveSegment[]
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
  apps: { id: string; name: string; automatic: boolean; inCall: boolean; custom: boolean }[]
  recording?: Recording
  work: { models: 'missing' | 'downloading' | 'ready'; recording?: string; progress?: number; queued: string[]; problem?: string }
  problems: string[]
  /** Another number means that some recording was changed, added or deleted. */
  changes: number
  live: 'off' | 'missing' | 'starting' | 'running' | 'failed'
  /** Whose live text is being made, also for a moment after the recording is over. */
  liveRecording?: string
}

export interface Preferences {
  transcribe: boolean
  /** Show the text while a call is being recorded. */
  live: boolean
  notifications: boolean
  /** 0 keeps the sound for good. */
  keepAudioDays: number
  openAtLogin: boolean
}
/** `keepAudioDaysBefore` is what the user saw. The app refuses the change if that is out of date. */
export type PreferencesChange = Partial<Preferences> & { keepAudioDaysBefore?: number }

export interface Program {
  id: string
  name: string
}

export interface Check {
  name: string
  ok: boolean
  detail: string
}

export interface StorageUse {
  models: { name: string; purpose: string; state: 'installed' | 'incomplete' | 'missing'; bytes: number; fullBytes: number }[]
  modelsFolder: string
  recordings: number
  soundBytes: number
  textBytes: number
  recordingsFolder: string
  freeBytes: number
}
