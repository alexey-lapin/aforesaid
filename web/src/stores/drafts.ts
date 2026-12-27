import { defineStore } from 'pinia'
import { ref } from 'vue'

interface Draft {
  text: string
  /** What was saved when the reader began, or what they were told about since. */
  over: string
}

/** Longer texts that are not saved yet, so that looking at another page does not lose them. Only as long as this page is open. */
export const useDraftsStore = defineStore('drafts', () => {
  const drafts = ref<Record<string, Draft | undefined>>({})
  /** Being saved, which can wait for an answer of the user. It goes on while another page is open. */
  const saving = ref<Record<string, boolean | undefined>>({})
  return { drafts, saving }
})
