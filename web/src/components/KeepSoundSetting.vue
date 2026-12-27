<script setup lang="ts">
import { computed, shallowRef, watch } from 'vue'
import type { Keeping } from '../api/types'
import { keepingLabel, oldEnough, type Sound } from '../lib/keeping'
import { useRecordings } from '../queries/recordings'
import SettingRow from './SettingRow.vue'

const { sound, keeping } = defineProps<{ sound: Sound; keeping: Keeping; title: string; description: string }>()
const emit = defineEmits<{ change: [keeping: Keeping] }>()
const days = computed(() => keeping[sound])
const { data: recordings } = useRecordings()

/** Also shows a number of days that was set with the command. */
const items = computed(() =>
  [...new Set([7, 30, 90, 365, days.value])].filter((d) => d > 0).sort((a, b) => a - b).concat(0).map((d) => ({ label: keepingLabel(d), value: d }))
)
/** Waits for a confirmation, because it would delete something. */
const wanted = shallowRef<number>()
const withWanted = (value: number): Keeping => ({ ...keeping, [sound]: value })
// Changed elsewhere meanwhile. The question was about something that is no longer so.
watch(() => [keeping.originals, keeping.merged].join(), () => (wanted.value = undefined))
const losing = computed(() => {
  if (!recordings.value || wanted.value === undefined) return ''
  // A shorter time for the originals can also let the merged sound go, because that never goes first.
  const count = Math.max(...(['originals', 'merged'] as const).map((s) => oldEnough(recordings.value!, s, withWanted(wanted.value!))))
  return count === 0 ? 'No recording is that old now. ' : `Now ${count === 1 ? '1 recording is' : `${count} recordings are`} that old. `
})

function choose(value: number) {
  const shorter = value !== 0 && (days.value === 0 || value < days.value)
  if (shorter) wanted.value = value
  else emit('change', withWanted(value))
}
function confirm() {
  if (wanted.value !== undefined) emit('change', withWanted(wanted.value))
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
