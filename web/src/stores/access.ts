import { defineStore } from 'pinia'
import { computed, shallowRef } from 'vue'
import { ApiError, request } from '../api/client'

const KEPT = 'aforesaid-key'

/** The key of this browser tab. It is kept while the tab is open and is worth nothing once the app has ended. */
export const useAccessStore = defineStore('access', () => {
  const key = shallowRef(sessionStorage.getItem(KEPT))
  const problem = shallowRef<string>()
  const allowed = computed(() => key.value !== null)

  function set(value: string | null) {
    key.value = value
    if (value === null) sessionStorage.removeItem(KEPT)
    else sessionStorage.setItem(KEPT, value)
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

  async function ask<T>(method: string, path: string, body?: unknown): Promise<T> {
    try {
      return await request<T>(method, `/v1/${path}`, body, key.value ?? undefined)
    } catch (error) {
      if (error instanceof ApiError && error.status === 403) set(null)
      throw error
    }
  }

  return { key, problem, allowed, enter, ask }
})
