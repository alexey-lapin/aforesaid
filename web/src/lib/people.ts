import type { SpeakerIdentity } from '../api/types'

export type Speakers = Record<string, SpeakerIdentity>

/** What to call a speaker. A mere suggestion is not used. Numbers belong to one text of one recording. */
export function speakerName(speaker: string | undefined, speakers: Speakers = {}): string {
  if (!speaker) return 'Unknown'
  if (speaker === 'you') return 'You'
  const who = speakers[speaker]
  return (who?.source !== 'suggested' && who?.name) || `Speaker ${speaker.slice(1)}`
}

/** The name to ask the reader about. */
export function suggestedName(speaker: string | undefined, speakers: Speakers): string | undefined {
  const who = speaker ? speakers[speaker] : undefined
  return who?.source === 'suggested' ? who.name : undefined
}

export const personName = (person: { name?: string }) => person.name ?? 'No name'

export const sameName = (a: string | undefined, b: string) => a?.trim().toLocaleLowerCase() === b.trim().toLocaleLowerCase()
