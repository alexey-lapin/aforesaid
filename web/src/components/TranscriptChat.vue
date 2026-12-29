<script setup lang="ts">
import { useEventListener } from '@vueuse/core'
import { computed, nextTick, onMounted, shallowRef, useTemplateRef, watch } from 'vue'
import type { Line, Translations } from '../api/types'
import type { Speakers } from '../lib/people'
import { lineAt, type Turn } from '../lib/turns'
import TranscriptTurn from './TranscriptTurn.vue'

const { turns, lines, time, playing, live, hidesTranslations } = defineProps<{
  turns: Turn[]
  lines: Line[]
  time: number
  playing: boolean
  speakers: Speakers
  translations: Translations
  startedAt: string
  timeZone: string
  /** False once the sound is deleted. The text can then only be read. */
  playable: boolean
  /** The text is growing. The newest line then stays in view. */
  live?: boolean
  hidesTranslations?: boolean
}>()
const emit = defineEmits<{ play: [time: number]; name: [speaker: string] }>()

const area = useTemplateRef('area')
/** The text moves along with the sound until the reader moves it. */
const following = shallowRef(true)

const current = computed(() => (playing || time > 0 ? lineAt(lines, time)?.id : undefined))
const turnOfLine = computed(() => new Map(turns.flatMap((turn, index) => turn.lines.map((line) => [line.id, index] as const))))
const currentTurn = computed(() => (current.value === undefined ? undefined : turnOfLine.value.get(current.value)))

function show() {
  if (live) return area.value?.virtualizer?.scrollToIndex(turns.length - 1, { align: 'end' })
  if (currentTurn.value !== undefined) area.value?.virtualizer?.scrollToIndex(currentTurn.value, { align: 'center' })
}
watch(currentTurn, () => {
  if (following.value) show()
})
// Opened at a moment, for example from a search.
onMounted(async () => {
  if (live || currentTurn.value === undefined) return
  await nextTick()
  show()
})
watch(() => playing, (now) => {
  if (now) follow()
})
watch(() => lines, async () => {
  if (!live || !following.value) return
  await nextTick() // the new bubble must be there first
  show()
}, { immediate: true })
watch(() => hidesTranslations, async () => {
  if (!following.value || !(live || playing)) return
  await nextTick() // every bubble has another height now
  show()
})
function follow() {
  following.value = true
  show()
}

const SCROLL_KEYS = ['ArrowUp', 'ArrowDown', 'PageUp', 'PageDown', 'Home', 'End']
const element = () => area.value?.$el as HTMLElement | undefined
useEventListener(element, ['wheel', 'touchmove'], () => (following.value = false), { passive: true })
useEventListener(element, 'keydown', (event: KeyboardEvent) => {
  if (SCROLL_KEYS.includes(event.key)) following.value = false
})
const virtualize = { estimateSize: 96, paddingStart: 24, paddingEnd: 24, getItemKey: (index: number) => turns[index]?.id ?? index }
</script>

<template>
  <div class="relative min-h-0 flex-1">
    <UScrollArea ref="area" v-slot="{ item, index }" :items="turns" :virtualize="virtualize" class="h-full -outline-offset-2 outline-primary focus-visible:outline-2" tabindex="0" aria-label="Transcript">
      <TranscriptTurn
        :turn="item" :current="currentTurn === index ? current : undefined" :started-at="startedAt"
        :time-zone="timeZone" :playable="playable" :live="live" :speakers="speakers" :translations="hidesTranslations ? {} : translations" @play="emit('play', $event)" @name="emit('name', $event)"
      />
    </UScrollArea>
    <UButton
      v-if="(playing || live) && !following" icon="i-lucide-locate" :label="live ? 'Go to the newest' : 'Go to what is playing'" color="neutral" variant="solid" size="sm"
      class="absolute bottom-4 left-1/2 -translate-x-1/2" @click="follow"
    />
  </div>
</template>
