<script setup lang="ts">
import { computed } from 'vue'
import type { Line } from '../api/types'
import { clock } from '../lib/time'
import { speakerName, talkTimes, voiceColor } from '../lib/turns'

const { lines } = defineProps<{ lines: Line[]; length?: string }>()
const people = computed(() => talkTimes(lines))
const count = computed(() => people.value.filter((p) => p.speaker).length)
</script>

<template>
  <ul aria-label="Highlights" class="flex min-w-0 flex-wrap items-center gap-x-5 gap-y-1 px-6 py-2 text-sm text-muted">
    <li v-if="length" class="tabular-nums">{{ length }} long</li>
    <li v-if="count">{{ count === 1 ? '1 speaker' : `${count} speakers` }}</li>
    <li v-for="person in people" :key="person.speaker ?? ''" class="flex items-center gap-1.5">
      <span class="size-2 rounded-full" :style="{ background: voiceColor(person.speaker) }" />
      <span class="text-toned">{{ speakerName(person.speaker) }}</span>
      <span class="tabular-nums">{{ clock(person.seconds) }}</span>
    </li>
  </ul>
</template>
