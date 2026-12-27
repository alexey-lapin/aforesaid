<script setup lang="ts">
import { computed } from 'vue'
import { clock } from '../lib/time'
import { voiceColor, type Turn } from '../lib/turns'

const { turns, time, duration } = defineProps<{ turns: Turn[]; time: number; duration: number; disabled: boolean }>()
const emit = defineEmits<{ seek: [time: number] }>()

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
const place = computed(() => (duration ? Math.min(time / duration, 1) * 100 : 0))
</script>

<template>
  <div class="strip">
    <svg viewBox="0 0 1000 24" preserveAspectRatio="none" aria-hidden="true">
      <path v-for="voice in voices" :key="voice.color" :d="voice.path" :fill="voice.color" />
    </svg>
    <span class="needle" :style="{ left: `${place}%` }" />
    <input
      type="range" min="0" :max="duration" step="1" :value="time" :disabled="disabled" aria-label="Place in the recording" :aria-valuetext="clock(time)"
      @input="emit('seek', Number(($event.target as HTMLInputElement).value))"
    />
  </div>
</template>

<style scoped>
.strip {
  position: relative;
  height: 2rem;
  border-radius: 0.25rem;
  background: var(--ui-bg-elevated);
}
.strip:focus-within {
  outline: 2px solid var(--ui-primary);
  outline-offset: 2px;
}
.strip svg {
  position: absolute;
  inset: 0.25rem 0;
  width: 100%;
  height: calc(100% - 0.5rem);
}
.needle {
  position: absolute;
  top: -0.25rem;
  bottom: -0.25rem;
  width: 2px;
  margin-left: -1px;
  background: var(--ui-text-highlighted);
}
.strip input {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
  margin: 0;
  opacity: 0;
  cursor: pointer;
}
</style>
