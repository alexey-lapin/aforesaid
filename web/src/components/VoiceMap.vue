<script setup lang="ts">
import { computed } from 'vue'
import { voiceColor, type Turn } from '../lib/turns'

/** Who spoke when. */
const { turns, duration } = defineProps<{ turns: Turn[]; duration: number }>()

/** One path per voice, however long the call is. You are below the middle and the others above, as they alternate in the chat. */
const voices = computed(() => {
  const paths = new Map<string, string>()
  if (!duration) return []
  for (const t of turns) {
    const color = voiceColor(t.speaker)
    const x = (t.start / duration) * 1000
    const width = Math.max(((t.end - t.start) / duration) * 1000, 1)
    paths.set(color, `${paths.get(color) ?? ''}M${x.toFixed(1)} ${t.mine ? 13 : 1}h${width.toFixed(1)}v10h-${width.toFixed(1)}z`)
  }
  return [...paths].map(([color, path]) => ({ color, path }))
})
</script>

<template>
  <svg viewBox="0 0 1000 24" preserveAspectRatio="none" aria-hidden="true">
    <path v-for="voice in voices" :key="voice.color" :d="voice.path" :fill="voice.color" />
  </svg>
</template>

<style scoped>
svg {
  display: block;
  width: 100%;
  height: 2rem;
  padding: 0.25rem 0;
  border-radius: 0.25rem;
  background: var(--ui-bg-elevated);
}
</style>
