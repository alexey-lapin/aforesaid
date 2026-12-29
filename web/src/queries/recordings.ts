import { useQuery } from '@pinia/colada'
import { toValue, type MaybeRefOrGetter } from 'vue'
import type { LiveText, Recording, RecordingChange, RecordingFiles, SpeechChoice, Status, Transcript } from '../api/types'
import { useAccessStore } from '../stores/access'
import { useChange } from './change'
import { keys } from './keys'

const path = (id: string) => `recordings/${encodeURIComponent(id)}`

export function useStatus() {
  const access = useAccessStore()
  return useQuery({ key: keys.status, query: ({ signal }) => access.ask<Status>('GET', 'status', undefined, signal), staleTime: 1000 })
}

export function useRecordings() {
  const access = useAccessStore()
  return useQuery({ key: keys.recordings, query: ({ signal }) => access.ask<Recording[]>('GET', 'recordings', undefined, signal) })
}

/** Finished transcripts never change, so one that is here is not fetched again. */
export function useTranscript(id: MaybeRefOrGetter<string>, revision: MaybeRefOrGetter<number | undefined>) {
  const access = useAccessStore()
  return useQuery({
    key: () => [...keys.transcript(toValue(id)), toValue(revision) ?? 0],
    query: ({ signal }) => access.ask<Transcript>('GET', `${path(toValue(id))}/transcripts/${toValue(revision)}`, undefined, signal),
    enabled: () => toValue(revision) !== undefined,
    staleTime: Infinity
  })
}

/** The live text of a finished recording. Empty if there was none. */
export function useSavedLive(id: MaybeRefOrGetter<string>, ready: MaybeRefOrGetter<boolean>) {
  const access = useAccessStore()
  return useQuery({
    key: () => keys.live(toValue(id)),
    query: ({ signal }) => access.ask<LiveText>('GET', `${path(toValue(id))}/live`, undefined, signal),
    enabled: () => toValue(ready),
    staleTime: Infinity
  })
}

/** For a sound that is only wanted after a click. */
export function useFindSound() {
  const access = useAccessStore()
  return async (id: string) => (await access.ask<{ url: string }>('POST', `${path(id)}/listen`)).url
}

/** The address of the sound. The first time, the app has to prepare it, which can take a while. */
export function useSound(id: MaybeRefOrGetter<string>, ready: MaybeRefOrGetter<boolean>) {
  const access = useAccessStore()
  return useQuery({
    key: () => keys.sound(toValue(id)),
    query: ({ signal }) => access.ask<{ url: string; problems: string[] }>('POST', `${path(toValue(id))}/listen`, undefined, signal),
    enabled: () => toValue(ready),
    staleTime: Infinity
  })
}

export function useFiles(id: MaybeRefOrGetter<string>) {
  const access = useAccessStore()
  return useQuery({
    key: () => [...keys.files, toValue(id)],
    query: ({ signal }) => access.ask<RecordingFiles>('GET', `${path(toValue(id))}/files`, undefined, signal),
    staleTime: 0
  })
}

/** The call of one app, or you and the chosen apps. The app refuses if that is not what it would record now. */
export const useStart = () => useChange<{ app: string; inCall: true } | { chosen: string[] }>((access, what) => access.ask('POST', 'start', what))
export const useAutomatic = () => useChange<boolean>((access, on) => access.ask('POST', 'automatic', { on }))
/** Names the recording, so that a late click never changes the next one. */
export const useControl = () =>
  useChange<{ action: 'stop' | 'pause' | 'resume'; id: string }>((access, { action, id }) => access.ask('POST', action, { id }))
/** `speech` only counts for this time. Without it, the settings decide. */
export const useTranscribe = () => 
  useChange<{ id: string; speech?: SpeechChoice }>((access, { id, speech }) => access.ask('POST', `${path(id)}/transcribe`, { speech }))
export const useCancelTranscript = () => useChange<string>((access, id) => access.ask('POST', `${path(id)}/cancel`))
export const useChangeRecording = () =>
  useChange<{ id: string; change: RecordingChange }>((access, { id, change }) => access.ask('POST', path(id), change), keys.files)
export const useDelete = () => useChange<string>((access, id) => access.ask('DELETE', path(id)))
