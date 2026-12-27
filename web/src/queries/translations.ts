import { useQuery } from '@pinia/colada'
import { useIntervalFn } from '@vueuse/core'
import { toValue, watch, type MaybeRefOrGetter } from 'vue'
import type { Language, RecordingTranslations } from '../api/types'
import { useAccessStore } from '../stores/access'
import { useChange } from './change'
import { keys } from './keys'

export function useTranslations(id: MaybeRefOrGetter<string>, isLive: MaybeRefOrGetter<boolean>) {
  const access = useAccessStore()
  const query = useQuery({
    key: () => [...keys.translations, toValue(id)],
    query: ({ signal }) => access.ask<RecordingTranslations>('GET', `recordings/${encodeURIComponent(toValue(id))}/translations`, undefined, signal)
  })
  // Sentences of a finished text come one after another. During a call they arrive with the text, but not the reason why one is missing.
  const { pause, resume } = useIntervalFn(() => void query.refetch(), 3000, { immediate: false })
  watch(() => (query.data.value?.isWorking ?? false) || toValue(isLive), (more) => (more ? resume() : pause()), { immediate: true })
  watch(() => toValue(isLive), () => void query.refetch())
  return query
}

/** An empty language is no translation. */
export const useTranslate = () =>
  useChange<{ id: string; to: string; /** What the reader saw. */ isLive: boolean }>((access, { id, ...wanted }) => access.ask('POST', `recordings/${encodeURIComponent(id)}/translations`, wanted), keys.translations)

export function useLanguages() {
  const access = useAccessStore()
  return useQuery({ key: keys.languages, query: ({ signal }) => access.ask<Language[]>('GET', 'languages', undefined, signal) })
}
