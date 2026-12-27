import { useQuery } from '@pinia/colada'
import { toValue, type MaybeRefOrGetter } from 'vue'
import type { Summary, SummaryTool } from '../api/types'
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
export const useSummarize = () => useChange<string>((access, id) => access.ask('POST', path(id)), keys.summaries)
export const useCancelSummary = () => useChange<string>((access, id) => access.ask('POST', `${path(id)}/cancel`), keys.summaries)

export function useSummaryTools() {
  const access = useAccessStore()
  return useQuery({ key: keys.summaryTools, query: ({ signal }) => access.ask<SummaryTool[]>('GET', 'summary-tools', undefined, signal) })
}
