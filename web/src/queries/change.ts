import { useMutation, useQueryCache } from '@pinia/colada'
import { useAccessStore } from '../stores/access'
import { keys } from './keys'

/** An action of the user. A failure is always shown, and what the page shows is fetched again either way. */
export function useChange<T = void>(send: (access: ReturnType<typeof useAccessStore>, value: T) => Promise<unknown>, also: readonly string[] = keys.status) {
  const access = useAccessStore()
  const cache = useQueryCache()
  const toast = useToast()
  return useMutation({
    mutation: (value: T) => send(access, value),
    onError: (error) => {
      toast.add({ title: error.message, color: 'error', icon: 'i-lucide-circle-alert' })
    },
    onSettled: () => Promise.all([cache.invalidateQueries({ key: also }), cache.invalidateQueries({ key: keys.status }), cache.invalidateQueries({ key: keys.recordings })])
  })
}

