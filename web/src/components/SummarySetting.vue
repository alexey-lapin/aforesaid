<script setup lang="ts">
import { computed, shallowRef, watch } from 'vue'
import type { SummarySettings } from '../api/types'
import { useSummaryTools } from '../queries/summaries'
import SettingRow from './SettingRow.vue'

const { summary } = defineProps<{ summary: SummarySettings }>()
const emit = defineEmits<{ change: [change: Partial<SummarySettings>] }>()
const { data: tools } = useSummaryTools()

const NONE = 'none'
const items = computed(() => [
  { label: 'No summaries', value: NONE },
  ...(tools.value ?? []).map((t) => ({ label: t.installed ? t.name : `${t.name} (not found)`, value: t.id, disabled: !t.installed && summary.tool !== t.id })),
  // Only there once it was set in the terminal.
  ...(summary.command ? [{ label: 'Own command', value: 'command' }] : [])
])
const receiver = computed(() => {
  if (summary.tool === 'command') return `Runs: ${summary.command}`
  const tool = tools.value?.find((t) => t.id === summary.tool)
  return tool ? `Sends the text of a transcript to ${tool.receiver}. The sound stays here.` : 'A program on this Mac writes them. Most of them send the text to their provider.'
})

const wishes = shallowRef('')
watch(() => summary.wishes, (now) => (wishes.value = now ?? ''), { immediate: true })
function save() {
  if (wishes.value.trim() !== (summary.wishes ?? '')) emit('change', { wishes: wishes.value })
}
</script>

<template>
  <SettingRow title="Written by" :description="receiver">
    <USelect :model-value="summary.tool ?? NONE" :items="items" aria-label="Written by" class="w-44" @update:model-value="emit('change', { tool: $event === NONE ? '' : $event })" />
  </SettingRow>
  <template v-if="summary.tool">
    <SettingRow title="After every transcript" description="Without asking. Otherwise there is a button on each recording.">
      <USwitch :model-value="summary.automatic" aria-label="After every transcript" @update:model-value="emit('change', { automatic: $event })" />
    </SettingRow>
    <div class="space-y-2 py-3">
      <label for="wishes" class="font-medium text-highlighted">What a summary should be like</label>
      <UTextarea id="wishes" v-model="wishes" :rows="2" autoresize class="w-full" placeholder="In Russian. Only decisions and who does what." :maxlength="2000" @blur="save" />
    </div>
  </template>
</template>
