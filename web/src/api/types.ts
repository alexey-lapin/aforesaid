/** What the app answers. The same shapes as in Sources/AforesaidCore. */
export type TranscriptState = 'queued' | 'running' | 'done' | 'failed' | 'cancelled'

export interface Recording {
  id: string
  title: string
  /** Who made it up. Without it, the user did, and it stays. */
  titleFrom?: 'app' | 'summary'
  app: string
  startedAt: string
  endedAt?: string
  timeZone: string
  state: 'recording' | 'recorded' | 'interrupted' | 'discarding'
  warnings: string[]
  incomplete?: boolean
  /** The user wants this sound to stay, however old it is. */
  keepOriginals?: boolean
  keepMerged?: boolean
  /** The two original tracks are gone. The merged sound can still be heard. */
  originalsDeletedAt?: string
  /** All sound is gone, the transcript stays. */
  audioDeletedAt?: string
  transcript?: { state: TranscriptState; revision?: number; problem?: string }
}

/** Changes only what is named. */
export type RecordingChange = Partial<Pick<Recording, 'title' | 'keepOriginals' | 'keepMerged'>> & { /** What the reader saw. */ titleBefore?: string }

export interface RecordingFiles {
  folder: string
  files: { name: string; kind: 'original' | 'merged' | 'text' | 'other'; bytes: number }[]
  originals: SoundPlan
  merged: SoundPlan
  /** Who wrote the newest transcript and why, in words. */
  speech?: string
}
/** What happens to one kind of sound. The app decides, see SoundPlan in Sources/AforesaidCore. */
export interface SoundPlan {
  state: 'recording' | 'kept' | 'withOriginals' | 'needsTranscript' | 'until' | 'due' | 'deleted'
  at?: string
}

export interface Line {
  id: number
  track: 'mic' | 'remote'
  speaker?: string
  start: number
  end: number
  text: string
  flags?: ('overlap' | 'echo' | 'far')[]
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

export interface LineTranslation {
  to: string
  text: string
}
/** By line. */
export type Translations = Record<number, LineTranslation>
export interface RecordingTranslations {
  /** The transcript that `transcript` is about. */
  revision?: number
  to?: string
  live: Translations
  transcript: Translations
  /** Sentences that should have a translation and have none. */
  left: number
  isWorking: boolean
  problem?: string
}
export interface Language {
  id: string
  name: string
  /** False if macOS has to download it first. */
  installed: boolean
}

export interface Summary {
  state: 'queued' | 'done' | 'failed'
  /** The transcript it was made from. */
  revision?: number
  madeBy?: string
  /** Markdown. Stays while another one is being made. */
  text?: string
  problem?: string
}
export interface SummarySettings {
  /** For the shell. Without one there are no summaries. From the page, the app asks the user before it keeps one. */
  command?: string
  automatic: boolean
  /** Instead of the standard ones. */
  instructions?: string
  /** The summary also gives a title to recordings that the user has not named. */
  title?: boolean
  titleRules?: string
}
/** `commandBefore` is what the user saw. The app refuses the change if that is out of date. */
export type SummaryChange = Partial<SummarySettings> & { commandBefore?: string }
export interface SummaryGuide {
  /** The standard ones. */
  instructions: string
  examples: { name: string; command: string }[]
}

/** Only passed on. */
export interface PeopleFile { people: unknown[] }

export interface SearchHit {
  recording: string
  title: string
  startedAt: string
  timeZone: string
  line: number
  start: number
  speaker: string
  text: string
  /** The found words: first and one past the last character. */
  marks: [number, number][]
}
export interface SearchResult {
  hits: SearchHit[]
  more: boolean
  /** Recordings that could not be looked through yet. */
  left: number
}

export interface Transcript {
  recording: string
  revision: number
  duration: number
  partial: boolean
  warnings: string[]
  lines: Line[]
}

/** Who a speaker is, as far as anyone knows. `carried`: said about another text of the recording. `suggested`: only a question. */
export interface SpeakerIdentity {
  person: string
  name?: string
  source: 'confirmed' | 'carried' | 'suggested'
}
/** By speaker, for both texts. */
export interface RecordingSpeakers {
  /** The transcript that `transcript` is about. */
  revision?: number
  live: Record<string, SpeakerIdentity>
  transcript: Record<string, SpeakerIdentity>
}
/** One of `name`, `person` and `not`. Without a revision it is about the live text. */
export interface SpeakerChange {
  revision?: number
  speaker: string
  name?: string
  person?: string
  not?: string
}
export interface Person {
  id: string
  name?: string
  recordings: { id: string; title: string; startedAt: string }[]
  /** Where they can be heard alone, if that sound still exists. */
  sample?: { recording: string; start: number; end: number }
}

export interface Status {
  state: 'waiting' | 'off' | 'starting' | 'recording' | 'paused'
  automatic: boolean
  suspendedUntil?: string
  apps: { id: string; name: string; automatic: boolean; inCall: boolean; custom: boolean }[]
  recording?: Recording
  work: {
    /** The needed ones. Only while they are downloading, `progress` is about them. */
    models: 'missing' | 'waiting' | 'downloading' | 'ready'
    /** The IDs of the models that are being checked or downloaded. `progress` is about them. */
    downloading: string[]
    /** Those that come after what is being done now. */
    toDownload: string[]
    /** Only then there is a choice of who writes the text after a call. */
    hasParakeet: boolean
    recording?: string
    progress?: number
    queued: string[]
    problem?: string
  }
  problems: string[]
  /** Another number means that some recording was changed, added or deleted. */
  changes: number
  live: 'off' | 'missing' | 'starting' | 'running' | 'failed'
  /** Whose live text is being made, also for a moment after the recording is over. */
  liveRecording?: string
}

/** Which model writes down the others after a call. */
export type SpeechChoice = 'automatic' | 'gigaam' | 'parakeet'

/** Days until sound is deleted. 0 keeps it for good. */
export interface Keeping {
  originals: number
  merged: number
}
export interface Preferences {
  transcribe: boolean
  speech: SpeechChoice
  /** Show the text while a call is being recorded. */
  live: boolean
  notifications: boolean
  /** Where models are downloaded from. Without one, or when changed to an empty one, Hugging Face. */
  modelHost?: string
  /** The language for new recordings. Empty when it is changed to none. */
  translateTo?: string
  summary: SummarySettings
  keeping: Keeping
  openAtLogin: boolean
}
/** `keepingBefore` is what the user saw. The app refuses the change if that is out of date. */
export type PreferencesChange = Partial<Omit<Preferences, 'summary'>> & { keepingBefore?: Keeping; summary?: SummaryChange }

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
  models: { id: string; name: string; purpose: string; state: 'installed' | 'incomplete' | 'missing'; bytes: number; fullBytes: number; missingBytes: number; isOptional: boolean }[]
  modelsFolder: string
  recordings: number
  soundBytes: number
  textBytes: number
  recordingsFolder: string
  freeBytes: number
}
