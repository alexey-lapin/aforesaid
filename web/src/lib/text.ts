import { computed, shallowRef, toValue, watch, type MaybeRefOrGetter } from 'vue'
import type { Recording, Status } from '../api/types'
import { useSavedLive, useTranscript } from '../queries/recordings'
import { useTranslations } from '../queries/translations'
import { liveLines, useLive } from './live'

export type Tab = 'transcript' | 'summary' | 'live' | 'info'

/** Which text of a recording there is, and which one is shown. During the call it comes by itself. Afterwards it stays beside the
 *  transcript, which is better. */
export function useText(id: MaybeRefOrGetter<string>, recording: MaybeRefOrGetter<Recording | undefined>, status: MaybeRefOrGetter<Status | undefined>) {
  const { data: transcript, error, isLoading } = useTranscript(id, () => toValue(recording)?.transcript?.revision)
  /** Goes on for a moment after the recording, until the last words are there. */
  const follows = computed(() => toValue(status)?.liveRecording === toValue(id))
  const isLive = computed(() => toValue(recording)?.state === 'recording' || follows.value)
  const { lines: spoken, translations: spokenTranslations } = useLive(id, follows)
  const { data: saved } = useSavedLive(id, () => toValue(recording) !== undefined && !isLive.value)
  const savedLines = computed(() => liveLines(saved.value?.segments ?? []))

  const wanted = shallowRef<Tab>()
  watch(() => toValue(id), () => (wanted.value = undefined))
  const tabs = computed<Tab[]>(() => {
    if (isLive.value) return ['live', 'info']
    return [
      'transcript',
      ...(toValue(recording)?.transcript?.revision ? ['summary' as const] : []),
      ...(savedLines.value.length ? ['live' as const] : []),
      'info'
    ]
  })
  const tab = computed<Tab>({
    get: () => {
      if (wanted.value && tabs.value.includes(wanted.value)) return wanted.value
      return isLive.value || (savedLines.value.length && !transcript.value && !isLoading.value) ? 'live' : 'transcript'
    },
    set: (value) => (wanted.value = value)
  })
  const lines = computed(() => {
    if (isLive.value) return spoken.value
    if (tab.value === 'transcript') return transcript.value?.lines ?? []
    if (tab.value === 'live') return savedLines.value
    return transcript.value?.lines ?? savedLines.value
  })

  const { data: translated } = useTranslations(id, isLive)
  /** A translation waits for its own text, like a name. */
  const translations = computed(() => {
    if (isLive.value) return spokenTranslations.value // they come with the text and never late
    if (tab.value === 'live' || !transcript.value) return translated.value?.live ?? {}
    return (translated.value?.revision === transcript.value.revision && translated.value.transcript) || {}
  })
  return { translated, translations, transcript, error, isLoading, isLive, tabs, tab, lines }
}
