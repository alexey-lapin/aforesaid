import { useMutation, useQuery, useQueryCache } from '@pinia/colada'
import { toValue, type MaybeRefOrGetter } from 'vue'
import type { Recording, Status, Transcript } from '../api/types'
import { useAccessStore } from '../stores/access'

export const keys = {
  status: ['status'] as const,
  recordings: ['recordings'] as const,
  transcript: (id: string) => ['transcript', id] as const,
  sound: (id: string) => ['sound', id] as const
}

const path = (id: string) => `recordings/${encodeURIComponent(id)}`

export function useStatus() {
  const access = useAccessStore()
  return useQuery({ key: keys.status, query: ({ signal }) => access.ask<Status>('GET', 'status', undefined, signal), staleTime: 1000 })
}

export function useRecordings() {
  const access = useAccessStore()
  return useQuery({ key: keys.recordings, query: ({ signal }) => access.ask<Recording[]>('GET', 'recordings', undefined, signal) })
}

/** Finished transcripts never change, so each one is fetched once. */
export function useTranscript(id: MaybeRefOrGetter<string>, revision: MaybeRefOrGetter<number | undefined>) {
  const access = useAccessStore()
  return useQuery({
    key: () => [...keys.transcript(toValue(id)), toValue(revision) ?? 0],
    query: ({ signal }) => access.ask<Transcript>('GET', `${path(toValue(id))}/transcripts/${toValue(revision)}`, undefined, signal),
    enabled: () => toValue(revision) !== undefined,
    staleTime: Infinity
  })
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

function useChange<T = void>(send: (access: ReturnType<typeof useAccessStore>, value: T) => Promise<unknown>) {
  const access = useAccessStore()
  const cache = useQueryCache()
  const toast = useToast()
  return useMutation({
    mutation: (value: T) => send(access, value),
    onError: (error) => {
      toast.add({ title: error.message, color: 'error', icon: 'i-lucide-circle-alert' })
    },
    onSettled: () => Promise.all([cache.invalidateQueries({ key: keys.status }), cache.invalidateQueries({ key: keys.recordings })])
  })
}

export const useStart = () => useChange((access) => access.ask('POST', 'start', {}))
export const useAutomatic = () => useChange<boolean>((access, on) => access.ask('POST', 'automatic', { on }))
/** Names the recording, so that a late click never changes the next one. */
export const useControl = () =>
  useChange<{ action: 'stop' | 'pause' | 'resume'; id: string }>((access, { action, id }) => access.ask('POST', action, { id }))
export const useTranscribe = () => useChange<string>((access, id) => access.ask('POST', `${path(id)}/transcribe`))
export const useCancelTranscript = () => useChange<string>((access, id) => access.ask('POST', `${path(id)}/cancel`))
export const useDelete = () => useChange<string>((access, id) => access.ask('DELETE', path(id)))
