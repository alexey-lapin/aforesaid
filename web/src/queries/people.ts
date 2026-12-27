import { useMutation, useQuery } from '@pinia/colada'
import { toValue, type MaybeRefOrGetter } from 'vue'
import type { PeopleFile, Person, RecordingSpeakers, SpeakerChange } from '../api/types'
import { useAccessStore } from '../stores/access'
import { useChange } from './change'
import { keys } from './keys'

/** Who the speakers of a recording are. */
export function useSpeakers(id: MaybeRefOrGetter<string>) {
  const access = useAccessStore()
  return useQuery({
    key: () => [...keys.speakers, toValue(id)],
    query: ({ signal }) => access.ask<RecordingSpeakers>('GET', `recordings/${encodeURIComponent(toValue(id))}/speakers`, undefined, signal)
  })
}

export function usePeople() {
  const access = useAccessStore()
  return useQuery({ key: keys.people, query: ({ signal }) => access.ask<Person[]>('GET', 'people', undefined, signal) })
}

export const useNameSpeaker = () =>
  useChange<{ id: string; change: SpeakerChange }>(
    (access, { id, change }) => access.ask('POST', `recordings/${encodeURIComponent(id)}/speakers`, change), keys.speakers, keys.people)
/** In all recordings. An empty name takes it away. */
export const useRenamePerson = () =>
  useChange<{ id: string; name: string }>((access, { id, name }) => access.ask('POST', `people/${id}`, { name }), keys.speakers, keys.people)
export const useMergePeople = () =>
  useChange<{ id: string; into: string }>((access, { id, into }) => access.ask('POST', `people/${id}/merge`, { into }), keys.speakers, keys.people)
/** Names and voices for another Mac. */
export function useExportPeople() {
  const access = useAccessStore()
  return useMutation({ mutation: () => access.ask<PeopleFile>('GET', 'people/export') })
}
export const useImportPeople = () =>
  useChange<PeopleFile>((access, file) => access.ask('POST', 'people/import', file), keys.speakers, keys.people)
export const useForgetPerson = () => useChange<string>((access, id) => access.ask('DELETE', `people/${id}`), keys.speakers, keys.people)
