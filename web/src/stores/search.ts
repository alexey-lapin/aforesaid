import { defineStore } from 'pinia'
import { shallowRef } from 'vue'

/** What is looked for. Kept with the page in the history of this tab, so that going back leads to the same results, but never in the
 *  address: browsers remember addresses, also of what was deleted since. */
export const useSearchStore = defineStore('search', () => {
  const text = shallowRef('')
  const person = shallowRef('')

  /** After every change of the page. */
  function arrive(isSearch: boolean) {
    const kept = isSearch ? (history.state as { text?: string; person?: string } | null) : null
    text.value = kept?.text ?? ''
    person.value = kept?.person ?? ''
  }
  /** On the search page itself. */
  function change(to: { text?: string; person?: string }) {
    text.value = to.text ?? text.value
    person.value = to.person ?? person.value
    history.replaceState({ ...history.state, text: text.value, person: person.value }, '')
  }
  return { text, person, arrive, change }
})
