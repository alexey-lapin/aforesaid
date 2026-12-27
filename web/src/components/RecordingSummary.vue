<script setup lang="ts">
import { computed } from 'vue'
import { blocks } from '../lib/markdown'
import { usePreferences } from '../queries/settings'
import { useCancelSummary, useSummarize, useSummary, useSummaryTools } from '../queries/summaries'
import SummaryPieces from './SummaryPieces.vue'

const { id, revision } = defineProps<{ id: string; revision?: number; playable: boolean }>()
const emit = defineEmits<{ play: [time: number] }>()

const { data: summary, isPending } = useSummary(() => id)
const { data: preferences } = usePreferences()
const { data: tools } = useSummaryTools()
const { mutate: summarize, isLoading: asking } = useSummarize()
const { mutate: cancel } = useCancelSummary()

const content = computed(() => blocks(summary.value?.text ?? ''))
const working = computed(() => summary.value?.state === 'queued')
const isOld = computed(() => summary.value?.text !== undefined && summary.value.revision !== revision)
const chosen = computed(() => preferences.value?.summary.tool)
/** Said right where the button is, because the text can leave this Mac. */
const where = computed(() => {
  if (chosen.value === 'command') return 'Your own command gets the text of this transcript.'
  const tool = tools.value?.find((t) => t.id === chosen.value)
  return tool && `${tool.name} gets the text of this transcript and sends it to ${tool.receiver}.`
})
</script>

<template>
  <div class="min-h-0 flex-1 overflow-y-auto">
    <div v-if="!isPending && preferences" class="mx-auto max-w-2xl space-y-4 px-6 py-6">
      <div v-if="working" class="flex items-center gap-3 text-sm text-toned">
        <UProgress size="sm" class="w-24" /> A summary is being written.
        <UButton label="Cancel" size="sm" color="neutral" variant="ghost" @click="cancel(id)" />
      </div>
      <p v-else-if="summary?.state === 'failed'" class="text-sm break-words text-error">No {{ summary.text ? 'new ' : '' }}summary: {{ summary.problem }}</p>

      <article v-if="content.length" aria-label="Summary" class="space-y-3 leading-relaxed text-default">
        <template v-for="(block, index) in content" :key="index">
          <h2 v-if="block.kind === 'heading'" class="pt-3 text-lg font-semibold text-highlighted"><SummaryPieces :pieces="block.pieces" :playable="playable" @play="emit('play', $event)" /></h2>
          <component :is="block.ordered ? 'ol' : 'ul'" v-else-if="block.kind === 'list'" class="space-y-1.5 pl-5" :class="block.ordered ? 'list-decimal' : 'list-disc'">
            <li v-for="(item, n) in block.items" :key="n"><SummaryPieces :pieces="item" :playable="playable" @play="emit('play', $event)" /></li>
          </component>
          <p v-else><SummaryPieces :pieces="block.pieces" :playable="playable" @play="emit('play', $event)" /></p>
        </template>
      </article>

      <footer v-if="!working" class="space-y-3 text-sm text-muted" :class="{ 'border-t border-default pt-4': content.length }">
        <p v-if="content.length">Written by {{ summary?.madeBy }}. It can be wrong; the times lead to what was said.<template v-if="isOld"> There is a newer transcript since.</template></p>
        <p v-if="!chosen">Choose <ULink to="/settings" class="text-primary">in the settings</ULink> which program writes summaries.</p>
        <template v-else>
          <p>{{ where }}</p>
          <UButton :label="content.length ? 'Write it again' : 'Write a summary'" :loading="asking" :variant="content.length ? 'outline' : 'solid'" :color="content.length ? 'neutral' : 'primary'" @click="summarize(id)" />
        </template>
      </footer>
    </div>
  </div>
</template>
