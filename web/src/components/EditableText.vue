<script setup lang="ts">
import { computed, watchEffect } from 'vue'
import { useDraftsStore } from '../stores/drafts'

/** A longer text that only counts once it is saved. `save` says whether that worked; otherwise the draft stays. It also gets what the
 *  reader knows to be replaced. */
const { id, text, save, oneLine } = defineProps<{ id: string; label: string; help?: string; text: string; save: (text: string, over: string) => Promise<boolean>; oneLine?: boolean; placeholder?: string }>()

const store = useDraftsStore()
/** Nothing while it is the same as the saved text, so that a change made elsewhere shows. */
const draft = computed({
  get: () => store.drafts[id]?.text,
  set: (value) => { store.drafts[id] = value === undefined ? undefined : { text: value, over: store.drafts[id]?.over ?? text } }
})
const saving = computed(() => store.saving[id] === true)
const isChanged = computed(() => draft.value !== undefined)
watchEffect(() => { if (draft.value === text) draft.value = undefined })
/** Somebody else saved another text since the reader began. */
const isConflict = computed(() => !saving.value && store.drafts[id] !== undefined && store.drafts[id].over !== text)
function goOn() {
  if (draft.value !== undefined) store.drafts[id] = { text: draft.value, over: text }
}

async function keep() {
  const wanted = store.drafts[id]
  if (!wanted || saving.value || isConflict.value) return
  store.saving[id] = true
  if (await save(wanted.text.trim(), wanted.over) && draft.value === wanted.text) draft.value = undefined
  store.saving[id] = false
}
function enter(event: KeyboardEvent) {
  if (!oneLine || event.isComposing) return
  event.preventDefault()
  if (isChanged.value) void keep()
}
</script>

<template>
  <div class="space-y-2 py-3">
    <div class="flex items-center gap-2">
      <label :for="id" class="flex-1 text-sm font-medium text-highlighted">{{ label }}</label>
      <slot name="action" :saving="saving" :fill="(value: string) => { draft = value }" />
    </div>
    <p v-if="help" :id="`${id}-help`" class="text-sm text-muted">{{ help }}</p>
    <UTextarea
      :id="id" :model-value="draft ?? text" :rows="oneLine ? 1 : 3" autoresize :maxlength="4000" :placeholder="placeholder" :disabled="saving" spellcheck="false"
      :aria-describedby="help && `${id}-help`" class="w-full" :ui="{ base: oneLine ? 'font-mono text-xs/5 wrap-anywhere' : '' }"
      @update:model-value="draft = oneLine ? String($event).replace(/\s*\n\s*/g, ' ') : String($event)" @keydown.enter="enter"
    />
    <UAlert
      v-if="isConflict" color="warning" variant="subtle" title="This was changed elsewhere since you began." :ui="{ description: 'wrap-anywhere whitespace-pre-wrap' }"
      :description="text ? `Now it is: ${text}` : 'Now it is empty.'"
      :actions="[{ label: 'Take the new one', color: 'neutral', variant: 'outline', onClick: () => { draft = undefined } }, { label: 'Go on with mine', color: 'neutral', variant: 'ghost', onClick: goOn }]"
    />
    <div v-else-if="isChanged" class="flex items-center justify-end gap-2">
      <p class="mr-auto text-sm text-muted" role="status"><slot name="note" :saving="saving" /></p>
      <UButton label="Cancel" color="neutral" variant="ghost" :disabled="saving" @click="draft = undefined" />
      <UButton label="Save" :loading="saving" @click="keep" />
    </div>
  </div>
</template>
