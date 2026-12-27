<script setup lang="ts">
import { nextTick, shallowRef, useTemplateRef, watch } from 'vue'

const { title } = defineProps<{ title: string }>()
const editing = defineModel<boolean>('editing', { required: true })
const emit = defineEmits<{ rename: [title: string] }>()

const draft = shallowRef('')
/** The title may be changed elsewhere meanwhile. A draft nobody touched must not undo that. */
let before = ''
const field = useTemplateRef('field')
watch(editing, async (now) => {
  if (!now) return
  draft.value = before = title
  await nextTick()
  field.value?.inputRef?.select()
}, { flush: 'post' })

/** Also when the reader clicks elsewhere. An empty title changes nothing. */
function save() {
  if (!editing.value) return
  editing.value = false
  const wanted = draft.value.trim()
  if (wanted && wanted !== before) emit('rename', wanted)
}
</script>

<template>
  <UInput
    v-if="editing" ref="field" v-model="draft" aria-label="Title" maxlength="200" class="w-80 max-w-full"
    @keydown.enter="!$event.isComposing && save()" @keydown.esc="editing = false" @blur="save"
  />
  <button v-else type="button" title="Rename" class="group flex min-w-0 items-center gap-1.5 rounded text-left outline-primary hover:text-primary focus-visible:outline-2" @click="editing = true">
    <span class="truncate">{{ title }}</span>
    <UIcon name="i-lucide-pencil" class="size-3.5 shrink-0 opacity-0 transition-opacity group-hover:opacity-100 group-focus-visible:opacity-100" />
  </button>
</template>
