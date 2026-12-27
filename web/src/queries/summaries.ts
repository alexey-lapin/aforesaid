import { useQuery } from '@pinia/colada'
import { toValue, type MaybeRefOrGetter } from 'vue'
import type { Summary, SummaryGuide } from '../api/types'
import { useAccessStore } from '../stores/access'
import { useChange } from './change'
import { keys } from './keys'

const path = (id: string) => `recordings/${encodeURIComponent(id)}/summary`

/** Null if there is none. */
export function useSummary(id: MaybeRefOrGetter<string>) {
  const access = useAccessStore()
  return useQuery({
    key: () => [...keys.summaries, toValue(id)],
    query: ({ signal }) => access.ask<Summary | null>('GET', path(toValue(id)), undefined, signal)
  })
}
export const useSummarize = () => 
  /** `command` is the one that the user saw. */
  useChange<{ id: string; command: string }>((access, { id, command }) => access.ask('POST', path(id), { command }), keys.summaries, keys.preferences)
export const useCancelSummary = () => useChange<string>((access, id) => access.ask('POST', `${path(id)}/cancel`), keys.summaries)

export function useSummaryGuide() {
  const access = useAccessStore()
  return useQuery({ key: keys.summaryGuide, query: ({ signal }) => access.ask<SummaryGuide>('GET', 'summary-guide', undefined, signal) })
}
