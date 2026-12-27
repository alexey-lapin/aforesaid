<script setup lang="ts">
import { computed, shallowRef } from 'vue'
import { keepingLabel, losingSound, type Sound } from '../lib/keeping'
import { useRecordings } from '../queries/recordings'
import SettingRow from './SettingRow.vue'

const { sound, days } = defineProps<{ sound: Sound; days: number; title: string; description: string }>()
const emit = defineEmits<{ change: [days: number] }>()
const { data: recordings } = useRecordings()

/** Also shows a number of days that was set with the command. */
const items = computed(() =>
  [...new Set([7, 30, 90, 365, days])].filter((d) => d > 0).sort((a, b) => a - b).concat(0).map((d) => ({ label: keepingLabel(d), value: d }))
)
/** Waits for a confirmation, because it would delete something. */
const wanted = shallowRef<number>()
const losing = computed(() => {
  if (!recordings.value || wanted.value === undefined) return ''
  const count = losingSound(recordings.value, sound, wanted.value)
  return count === 0 ? 'No recording is that old now. ' : `Now that is the sound of ${count === 1 ? '1 recording' : `${count} recordings`}. `
})

function choose(value: number) {
  const shorter = value !== 0 && (days === 0 || value < days)
  if (shorter) wanted.value = value
  else emit('change', value)
}
function confirm() {
  if (wanted.value !== undefined) emit('change', wanted.value)
  wanted.value = undefined
}
</script>

<template>
  <SettingRow :title="title" :description="description">
    <USelect :model-value="days" :items="items" :aria-label="title" class="w-32" @update:model-value="choose" />
  </SettingRow>
  <UModal
    :open="wanted !== undefined" :title="`${title} for only ${keepingLabel(wanted ?? 0)}?`"
    :description="`Older sound is then deleted for good, after about a day in which you can still change this. ${losing}Transcripts stay.`"
    @update:open="wanted = undefined"
  >
    <template #footer>
      <UButton label="Leave as it is" color="neutral" variant="outline" @click="wanted = undefined" />
      <UButton :label="`Keep only ${keepingLabel(wanted ?? 0)}`" color="error" @click="confirm" />
    </template>
  </UModal>
</template>
