import { useMutation, useQuery } from '@pinia/colada'
import type { Check, Preferences, PreferencesChange, Program, StorageUse } from '../api/types'
import { useAccessStore } from '../stores/access'
import { useChange } from './change'
import { keys } from './keys'

export function usePreferences() {
  const access = useAccessStore()
  // Always asked again when the page is opened, because the command can change them too.
  return useQuery({ key: keys.preferences, staleTime: 0, query: ({ signal }) => access.ask<Preferences>('GET', 'settings', undefined, signal) })
}
/** Sends only what was changed, so that two open pages do not undo each other. */
export const useSetPreferences = () =>
  useChange<PreferencesChange>((access, changes) => access.ask('POST', 'settings', changes), keys.preferences)

export function usePrograms() {
  const access = useAccessStore()
  return useQuery({ key: keys.programs, query: ({ signal }) => access.ask<Program[]>('GET', 'programs', undefined, signal) })
}
/** With a name, the app is added to the list. */
export const useSetApp = () =>
  useChange<{ id: string; automatic: boolean; name?: string }>((access, app) => access.ask('POST', 'apps', app))
export const useRemoveApp = () => useChange<string>((access, id) => access.ask('DELETE', `apps/${encodeURIComponent(id)}`))

export function useStorage() {
  const access = useAccessStore()
  return useQuery({ key: keys.storage, staleTime: 0, query: ({ signal }) => access.ask<StorageUse>('GET', 'storage', undefined, signal) })
}
type Folder = { folder: 'models' | 'recordings' } | { folder: 'recording'; id: string }
export const useShowFolder = () => useChange<Folder>((access, folder) => access.ask('POST', 'show', folder))

/** With an ID, only this optional model. */
export const useDownloadModels = () =>
  useChange<string | undefined>((access, model) => access.ask('POST', 'models/download', { model }), keys.storage)
/** The app asks for the folder in a window of its own. */
export const useImportModels = () => useChange<void>((access) => access.ask('POST', 'models/import', {}), keys.storage)
export const useRemoveModel = () => useChange<string>((access, id) => access.ask('DELETE', `models/${encodeURIComponent(id)}`), keys.storage)
/** Plays a silent sound and may make macOS ask for a permission, so it only runs when the user wants it. */
export function useCheck() {
  const access = useAccessStore()
  return useMutation({ mutation: () => access.ask<Check[]>('POST', 'check') })
}
