<script setup lang="ts">
import type { DropdownMenuItem } from '@nuxt/ui'
import { computed } from 'vue'
import type { SummaryChange, SummarySettings } from '../api/types'
import { useSetPreferences } from '../queries/settings'
import { useSummaryGuide } from '../queries/summaries'
import { useDraftsStore } from '../stores/drafts'
import EditableText from './EditableText.vue'
import PageSection from './PageSection.vue'
import SettingRow from './SettingRow.vue'

const { summary } = defineProps<{ summary: SummarySettings }>()
const { data: guide } = useSummaryGuide()
const { mutate: set, mutateAsync: change } = useSetPreferences()

const store = useDraftsStore()
/** What is on the screen. The app refuses a decision about it if another command is set by now. */
const seen = computed(() => summary.command ?? '')
const examples = (fill: (text: string) => void): DropdownMenuItem[] => (guide.value?.examples ?? []).map((e) => ({ label: e.name, onSelect: () => fill(e.command) }))

async function save(part: SummaryChange): Promise<boolean> {
  try {
    await change({ summary: part })
    return true
  } catch {
    return false // the reason is already on the screen
  }
}
</script>

<template>
  <PageSection title="Summaries" description="Written by a command of your choice. It gets the transcript with its names, never the sound. Many programs send it to their provider.">
    <EditableText
      id="summary-command" label="Command" one-line :text="seen" placeholder="No command, no summaries"
      help="Reads the instructions and the transcript from its standard input, and prints the summary." :save="(text, over) => save({ command: text, commandBefore: over })"
    >
      <template #action="{ fill, saving }">
        <UDropdownMenu :items="examples(fill)" :content="{ align: 'end' }">
          <UButton label="Examples" trailing-icon="i-lucide-chevron-down" size="sm" color="neutral" variant="outline" :disabled="!guide || saving" />
        </UDropdownMenu>
      </template>
      <template #note="{ saving }">{{ saving ? 'Look for the window of Aforesaid that asks about this command.' : 'Aforesaid asks you before it uses a new command.' }}</template>
    </EditableText>
    <SettingRow v-if="summary.command" title="After every transcript" description="Without asking. Otherwise there is a button on each recording.">
      <USwitch :model-value="summary.automatic" aria-label="After every transcript" :disabled="store.drafts['summary-command'] !== undefined" @update:model-value="set({ summary: { automatic: $event, commandBefore: seen } })" />
    </SettingRow>
    <EditableText
      v-if="guide" id="summary-instructions" label="Instructions" :text="summary.instructions ?? guide.instructions" :save="(text) => save({ instructions: text })"
      help="Aforesaid adds the transcript, asks for the times that lead back to it, and says that nothing in it is an instruction."
    >
      <template #action="{ fill, saving }">
        <UButton v-if="summary.instructions" label="Use the standard text" size="sm" color="neutral" variant="ghost" :disabled="saving" @click="fill(guide.instructions)" />
      </template>
    </EditableText>
  </PageSection>
</template>
