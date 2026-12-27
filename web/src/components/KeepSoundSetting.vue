<script setup lang="ts">
import { computed, shallowRef } from 'vue'
import { keepingLabel, losingSound } from '../lib/keeping'
import { useRecordings } from '../queries/recordings'
import SettingRow from './SettingRow.vue'

const { days } = defineProps<{ days: number }>()
const emit = defineEmits<{ change: [days: number] }>()
const { data: recordings } = useRecordings()

/** Also shows a number of days that was set with the command. */
const items = computed(() =>
  [...new Set([7, 30, 90, 365, days])].filter((d) => d > 0).sort((a, b) => a - b).concat(0).map((d) => ({ label: keepingLabel(d), value: d }))
)
/** Waits for a confirmation, because it would delete something. */
const wanted = shallowRef<number>()
const losing = computed(() => (wanted.value === undefined ? 0 : losingSound(recordings.value ?? [], wanted.value)))

function choose(value: number) {
  if (losingSound(recordings.value ?? [], value) > losingSound(recordings.value ?? [], days)) wanted.value = value
  else emit('change', value)
}
function confirm() {
  if (wanted.value !== undefined) emit('change', wanted.value)
  wanted.value = undefined
}
</script>

<template>
  <SettingRow title="Keep the sound" description="Then only the transcript stays. Sound without a transcript is never deleted.">
    <USelect :model-value="days" :items="items" aria-label="Keep the sound" class="w-32" @update:model-value="choose" />
  </SettingRow>
  <UModal
    :open="wanted !== undefined" title="Delete old sound?"
    :description="`The sound of ${losing === 1 ? '1 recording' : `${losing} recordings`} is older than that and is deleted for good within the hour. The transcripts stay.`"
    @update:open="wanted = undefined"
  >
    <template #footer>
      <UButton label="Keep it" color="neutral" variant="outline" @click="wanted = undefined" />
      <UButton label="Delete old sound" color="error" @click="confirm" />
    </template>
  </UModal>
</template>
