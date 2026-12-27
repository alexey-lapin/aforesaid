import { defineStore } from 'pinia'
import { ref } from 'vue'

/** Longer texts that are not saved yet, so that looking at another page does not lose them. Only as long as this page is open. */
export const useDraftsStore = defineStore('drafts', () => {
  const texts = ref<Record<string, string | undefined>>({})
  return { texts }
})
