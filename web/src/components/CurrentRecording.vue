<script setup lang="ts">
import { useIntervalFn, useNow } from '@vueuse/core'
import { computed } from 'vue'
import type { Recording, Status } from '../api/types'
import { clock } from '../lib/time'

const { recording, state } = defineProps<{ recording: Recording; state: Status['state']; live: Status['live'] }>()
const isRunning = computed(() => state === 'recording')
const text = computed(() => (state === 'paused' ? 'Paused' : state === 'starting' ? 'Starting' : 'Recording now'))
const now = useNow({ scheduler: (tick) => useIntervalFn(tick, 1000) })
const since = computed(() => clock((now.value.getTime() - Date.parse(recording.startedAt)) / 1000))
</script>

<template>
  <section aria-label="Current recording" class="flex flex-wrap items-center gap-x-6 gap-y-4 rounded-lg p-5" :class="isRunning ? 'bg-error/10' : 'bg-elevated'">
    <div class="min-w-0 flex-1 basis-60">
      <p class="flex items-center gap-2 text-sm" :class="isRunning ? 'text-alert' : 'text-toned'">
        <span class="size-2.5 rounded-full" :class="isRunning ? 'bg-error' : 'bg-accented'" />
        <span>{{ text }}<template v-if="state !== 'starting'">, <span class="tabular-nums">{{ since }}</span></template></span>
      </p>
      <h2 class="mt-1 text-2xl font-semibold text-balance break-words text-highlighted">{{ recording.title }}</h2>
    </div>
    <UButton
      :label="live === 'starting' || live === 'running' ? 'Follow the live text' : 'Open recording'" size="lg" :color="isRunning ? 'error' : 'neutral'"
      :to="{ name: 'recording', params: { id: recording.id } }"
    />
  </section>
</template>
