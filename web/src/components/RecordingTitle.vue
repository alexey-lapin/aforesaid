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
  <button v-else type="button" title="Rename" class="min-w-0 truncate rounded text-left hover:text-primary" @click="editing = true">{{ title }}</button>
</template>
