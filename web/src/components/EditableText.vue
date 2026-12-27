<script setup lang="ts">
import { computed, shallowRef, watchEffect } from 'vue'
import { useDraftsStore } from '../stores/drafts'

/** A longer text that only counts once it is saved. `save` says whether that worked; otherwise the draft stays. */
const { id, text, save, oneLine } = defineProps<{ id: string; label: string; help?: string; text: string; save: (text: string) => Promise<boolean>; oneLine?: boolean; placeholder?: string }>()

const drafts = useDraftsStore()
/** Nothing while it is the same as the saved text, so that a change made elsewhere shows. */
const draft = computed({ get: () => drafts.texts[id], set: (value) => { drafts.texts[id] = value } })
const saving = shallowRef(false)
const isChanged = computed(() => draft.value !== undefined)
watchEffect(() => { if (draft.value === text) draft.value = undefined })

async function keep() {
  const wanted = draft.value
  if (wanted === undefined || saving.value) return
  saving.value = true
  if (await save(wanted.trim()) && draft.value === wanted) draft.value = undefined
  saving.value = false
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
    <div v-if="isChanged" class="flex items-center justify-end gap-2">
      <p class="mr-auto text-sm text-muted" role="status"><slot name="note" :saving="saving" /></p>
      <UButton label="Cancel" color="neutral" variant="ghost" :disabled="saving" @click="draft = undefined" />
      <UButton label="Save" :loading="saving" @click="keep" />
    </div>
  </div>
</template>
