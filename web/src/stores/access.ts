import { defineStore } from 'pinia'
import { computed, shallowRef } from 'vue'
import { ApiError, request } from '../api/client'
import { events, type ServerEvent } from '../api/events'

const KEPT = 'aforesaid-key'

/** Some browser settings forbid storage. The page then works until it is reloaded. */
function stored(action: (storage: Storage) => string | null | void): string | null {
  try {
    return action(sessionStorage) ?? null
  } catch {
    return null
  }
}

/** The key of this browser tab. It is kept while the tab is open and is worth nothing once the app has ended. */
export const useAccessStore = defineStore('access', () => {
  const key = shallowRef(stored((s) => s.getItem(KEPT)))
  const problem = shallowRef<string>()
  const allowed = computed(() => key.value !== null)

  function set(value: string | null) {
    key.value = value
    stored((s) => (value === null ? s.removeItem(KEPT) : s.setItem(KEPT, value)))
  }

  /** Exchanges the code from the address for a key, and takes the code out of the address and the history. */
  async function enter() {
    const code = new URLSearchParams(location.hash.slice(1)).get('code')
    if (!code) return
    history.replaceState(history.state, '', location.pathname + location.search)
    try {
      set((await request<{ key: string }>('POST', '/page/key', { code })).key)
    } catch (error) {
      // A tab that already has a key goes on with it.
      if (!allowed.value) problem.value = (error as Error).message
    }
  }

  async function ask<T>(method: string, path: string, body?: unknown, signal?: AbortSignal): Promise<T> {
    try {
      return await request<T>(method, `/v1/${path}`, body, key.value ?? undefined, signal)
    } catch (error) {
      if (error instanceof ApiError && error.status === 403) set(null)
      throw error
    }
  }

  /** News from the app, until it has no more or the connection ends. */
  async function* follow(path: string, signal: AbortSignal): AsyncGenerator<ServerEvent> {
    const response = await fetch(`/v1/${path}`, { headers: { Authorization: `Bearer ${key.value}` }, signal })
    if (response.status === 403) set(null)
    if (!response.ok || !response.body) throw new ApiError(`Unexpected answer ${response.status}.`, response.status)
    yield* events(response.body)
  }

  return { key, problem, allowed, enter, ask, follow }
})
