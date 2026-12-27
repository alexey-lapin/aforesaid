<script setup lang="ts">
import { computed } from 'vue'
import { clock } from '../lib/time'
import type { Turn } from '../lib/turns'
import VoiceStrip from './VoiceStrip.vue'

const { rate } = defineProps<{ turns: Turn[]; time: number; duration: number; playing: boolean; rate: number; ready: boolean; problem?: string }>()
const emit = defineEmits<{ toggle: []; seek: [time: number]; rate: [rate: number] }>()

const RATES = [1, 1.25, 1.5, 2]
const nextRate = computed(() => RATES[(RATES.indexOf(rate) + 1) % RATES.length]!)
</script>

<template>
  <section aria-label="Player" class="flex shrink-0 items-center gap-3 border-t border-default px-4 py-3">
    <p v-if="problem" class="text-sm text-error">{{ problem }}</p>
    <template v-else>
      <UButton
        :icon="playing ? 'i-lucide-pause' : 'i-lucide-play'" :aria-label="playing ? 'Pause playback' : 'Play'" size="lg" class="rounded-full"
        :loading="!ready" :disabled="!ready" @click="emit('toggle')"
      />
      <span class="w-14 text-right text-sm text-toned tabular-nums">{{ clock(time) }}</span>
      <VoiceStrip :turns="turns" :time="time" :duration="duration" :disabled="!ready" class="flex-1" @seek="emit('seek', $event)" />
      <span class="w-14 text-sm text-muted tabular-nums">{{ clock(duration) }}</span>
      <UButton
        :label="`${rate}×`" :aria-label="`Speed ${rate}, change to ${nextRate}`" color="neutral" variant="ghost" class="w-14 justify-center tabular-nums"
        @click="emit('rate', nextRate)"
      />
    </template>
  </section>
</template>
