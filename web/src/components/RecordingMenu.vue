<script setup lang="ts">
import type { DropdownMenuItem } from '@nuxt/ui'
import { computed, shallowRef } from 'vue'
import type { Recording } from '../api/types'
import { useCancelTranscript, useTranscribe } from '../queries/recordings'

const { recording, busy } = defineProps<{ recording: Recording; busy: boolean }>()
const emit = defineEmits<{ delete: [] }>()

const asking = shallowRef(false)
const { mutate: transcribe } = useTranscribe()
const { mutate: cancel } = useCancelTranscript()

const items = computed<DropdownMenuItem[][]>(() => [
  // A transcript is made from the sound.
  recording.audioDeletedAt ? [] : [
    busy
      ? { label: 'Cancel transcript', icon: 'i-lucide-x', onSelect: () => cancel(recording.id) }
      : { label: recording.transcript?.revision ? 'Make transcript again' : 'Make transcript', icon: 'i-lucide-text', onSelect: () => transcribe(recording.id) }
  ],
  [{ label: 'Delete…', icon: 'i-lucide-trash-2', color: 'error', onSelect: () => { asking.value = true } }]
])

function confirm() {
  asking.value = false
  emit('delete')
}
</script>

<template>
  <UDropdownMenu :items="items">
    <UButton icon="i-lucide-ellipsis" aria-label="More" color="neutral" variant="ghost" />
  </UDropdownMenu>
  <UModal v-model:open="asking" title="Delete this recording?" :description="`The sound and transcript of “${recording.title}” are deleted for good.`">
    <template #footer>
      <UButton label="Keep" color="neutral" variant="outline" @click="asking = false" />
      <UButton label="Delete" color="error" @click="confirm" />
    </template>
  </UModal>
</template>
