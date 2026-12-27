<script setup lang="ts">
import { useIntervalFn, useNow } from '@vueuse/core'
import { computed, shallowRef, useId, watch } from 'vue'
import type { Keeping } from '../api/types'
import { isPeriod, keepingLabel, LONGEST, losing, type Sound } from '../lib/keeping'
import { useRecordings } from '../queries/recordings'
import SettingRow from './SettingRow.vue'

const { sound, keeping } = defineProps<{ sound: Sound; keeping: Keeping; title: string; description: string }>()
const emit = defineEmits<{ change: [keeping: Keeping] }>()
const days = computed(() => keeping[sound])
const { data: recordings } = useRecordings()

const CUSTOM = -1
/** Also shows a number of days of one's own. */
const items = computed(() =>
  [...new Set([7, 30, 90, 365, days.value])].filter((d) => d > 0).sort((a, b) => a - b).concat(0).map((d) => ({ label: keepingLabel(d), value: d }))
    .concat({ label: 'Custom…', value: CUSTOM })
)
/** What the dialog is about: a number of one's own, or only a confirmation, because it would delete something. */
const asking = shallowRef<'custom' | 'shorter'>()
const wanted = shallowRef<number>()
const withWanted = (value: number): Keeping => ({ ...keeping, [sound]: value })
const isShorter = (value: number) => value !== 0 && (days.value === 0 || value < days.value)
const isValid = computed(() => isPeriod(wanted.value))
const deletes = computed(() => isValid.value && isShorter(wanted.value!))
const open = computed({ get: () => asking.value !== undefined, set: (now) => { if (!now) asking.value = undefined } })
// Changed elsewhere meanwhile. The question was about something that is no longer so.
watch(() => [keeping.originals, keeping.merged].join(), () => (asking.value = undefined))
/** The dialog can stay open while a recording gets old enough. */
const now = useNow({ scheduler: (tick) => useIntervalFn(tick, 1000) })
const effect = computed(() => {
  if (!recordings.value || !deletes.value) return ''
  const count = losing(recordings.value, keeping, withWanted(wanted.value!), now.value.getTime())
  if (count === 0) return 'No recording loses sound by this right now. '
  return `This affects ${count === 1 ? '1 recording' : `${count} recordings`} right now. `
})

function choose(value: number) {
  wanted.value = value === CUSTOM ? days.value || undefined : value
  if (value === CUSTOM) asking.value = 'custom'
  else if (isShorter(value)) asking.value = 'shorter'
  else emit('change', withWanted(value))
}
function confirm() {
  if (!isValid.value) return
  asking.value = undefined
  if (wanted.value !== days.value) emit('change', withWanted(wanted.value!))
}
const form = useId()
</script>

<template>
  <SettingRow :title="title" :description="description">
    <USelect :model-value="days" :items="items" :aria-label="title" class="w-32" @update:model-value="choose" />
  </SettingRow>
  <UModal
    v-model:open="open" :title="asking === 'custom' ? title : `${title} for only ${keepingLabel(wanted ?? 0)}?`"
    :description="asking === 'custom' ? 'Choose how long.' : undefined"
  >
    <template #body>
      <form :id="form" class="space-y-4 text-sm text-toned" @submit.prevent="confirm">
        <UFormField v-if="asking === 'custom'" label="Days" :error="wanted === undefined || isValid ? undefined : `A whole number from 1 to ${LONGEST}.`">
          <UInput v-model.number="wanted" type="number" inputmode="numeric" min="1" :max="LONGEST" step="1" autofocus class="w-32" />
        </UFormField>
        <p v-if="deletes" role="status">Older sound is then deleted for good, after about a day in which you can still change this. {{ effect }}Transcripts stay.</p>
      </form>
    </template>
    <template #footer>
      <UButton label="Leave as it is" color="neutral" variant="outline" @click="open = false" />
      <UButton type="submit" :form="form" :disabled="!isValid" :label="deletes ? `Keep only ${keepingLabel(wanted!)}` : 'Save'" :color="deletes ? 'error' : 'primary'" />
    </template>
  </UModal>
</template>
