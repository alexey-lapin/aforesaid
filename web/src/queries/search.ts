import { useQuery } from '@pinia/colada'
import { toValue, type MaybeRefOrGetter } from 'vue'
import type { SearchResult } from '../api/types'
import { useAccessStore } from '../stores/access'
import { keys } from './keys'

/** The words go into the body and not into an address, so that no list of addresses keeps them. */
export function useSearch(text: MaybeRefOrGetter<string>, person: MaybeRefOrGetter<string | undefined>, limit: MaybeRefOrGetter<number>) {
  const access = useAccessStore()
  return useQuery({
    key: () => [...keys.search, toValue(text), toValue(person) ?? '', toValue(limit)],
    query: ({ signal }) => access.ask<SearchResult>('POST', 'search', { text: toValue(text), person: toValue(person), limit: toValue(limit) }, signal),
    enabled: () => toValue(text) !== '',
    // The last answer stays while the next one is on its way, so that the list does not blink with every letter.
    placeholderData: (last) => last
  })
}
