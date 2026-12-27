<script setup lang="ts">
import type { DropdownMenuItem } from '@nuxt/ui'
import { computed, shallowRef } from 'vue'
import type { Recording } from '../api/types'
import { SPEECH } from '../lib/speech'
import { useCancelTranscript, useTranscribe } from '../queries/recordings'
import { useShowFolder } from '../queries/settings'

/** `canChoose`: there is more than one model for the text. */
const { recording, busy, canChoose } = defineProps<{ recording: Recording; busy: boolean; canChoose: boolean }>()
const emit = defineEmits<{ delete: [] }>()

const asking = shallowRef(false)
const { mutate: transcribe } = useTranscribe()
const { mutate: cancel } = useCancelTranscript()
const { mutate: show } = useShowFolder()

const items = computed<DropdownMenuItem[][]>(() => [
  [
    { label: 'Show in Finder', icon: 'i-lucide-folder', onSelect: () => show({ folder: 'recording', id: recording.id }) }
  ],
  // A transcript is made from the original tracks.
  recording.state === 'recording' || recording.audioDeletedAt || recording.originalsDeletedAt ? [] : [
    busy
      ? { label: 'Cancel transcript', icon: 'i-lucide-x', onSelect: () => cancel(recording.id) }
      : {
          label: recording.transcript?.revision ? 'Make transcript again' : 'Make transcript', icon: 'i-lucide-text',
          ...(canChoose
            ? {
                children: [
                  { type: 'label' as const, label: 'The others’ words by' },
                  ...SPEECH.map(({ value, label }) => ({ label, onSelect: () => transcribe({ id: recording.id, speech: value }) }))
                ]
              }
            // Also when it failed with a model that is gone.
            : { onSelect: () => transcribe({ id: recording.id, speech: 'automatic' }) })
        }
  ],
  recording.state === 'recording' ? [] : [{ label: 'Delete…', icon: 'i-lucide-trash-2', color: 'error', onSelect: () => { asking.value = true } }]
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
