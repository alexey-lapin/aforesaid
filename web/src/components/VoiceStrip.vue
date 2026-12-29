<script setup lang="ts">
import { computed } from 'vue'
import { clock } from '../lib/time'
import type { Turn } from '../lib/turns'
import VoiceMap from './VoiceMap.vue'

const { time, duration } = defineProps<{ turns: Turn[]; time: number; duration: number; disabled: boolean }>()
const emit = defineEmits<{ seek: [time: number] }>()

const place = computed(() => (duration ? Math.min(time / duration, 1) * 100 : 0))
</script>

<template>
  <div class="strip">
    <VoiceMap :turns="turns" :duration="duration" />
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
}
.strip:focus-within {
  border-radius: 0.25rem;
  outline: 2px solid var(--ui-primary);
  outline-offset: 2px;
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
