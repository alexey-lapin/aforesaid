<script setup lang="ts">
import { computed } from 'vue'
import type { Line } from '../api/types'
import { clock } from '../lib/time'
import { speakerName, type Speakers } from '../lib/people'
import { talkTimes, voiceColor } from '../lib/turns'
import PageSection from './PageSection.vue'

const { lines, speakers } = defineProps<{ lines: Line[]; speakers: Speakers }>()
const emit = defineEmits<{ name: [speaker: string] }>()
const people = computed(() => talkTimes(lines, speakers))
const all = computed(() => people.value.reduce((sum, p) => sum + p.seconds, 0))
const share = (seconds: number) => (all.value ? Math.round((seconds / all.value) * 100) : 0)
</script>

<template>
  <PageSection title="Speakers" description="How long each of them talked, and their share of all speech.">
    <ul aria-label="Speakers" class="divide-y divide-default">
      <li v-for="person in people" :key="person.speaker ?? ''" class="grid grid-cols-[minmax(0,1fr)_4rem_2.5rem] sm:grid-cols-[minmax(0,1fr)_12rem_4rem_2.5rem] items-center gap-4 py-3 text-sm">
        <button
          v-if="person.speaker && person.speaker !== 'you'" type="button" title="Say who this is"
          class="justify-self-start truncate rounded font-medium text-highlighted outline-primary hover:underline focus-visible:outline-2" @click="emit('name', person.speaker)"
        >{{ speakerName(person.speaker, speakers) }}</button>
        <span v-else class="truncate font-medium text-highlighted">{{ speakerName(person.speaker) }}</span>
        <span class="hidden h-1.5 overflow-hidden sm:block rounded-full bg-elevated" aria-hidden="true">
          <span class="block h-full rounded-full" :style="{ width: `${share(person.seconds)}%`, background: voiceColor(person.speaker) }" />
        </span>
        <span class="text-right text-toned tabular-nums">{{ clock(person.seconds) }}</span>
        <span class="text-right text-muted tabular-nums">{{ share(person.seconds) }}%</span>
      </li>
    </ul>
  </PageSection>
</template>
