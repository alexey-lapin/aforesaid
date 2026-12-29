<script setup lang="ts">
import { useIntervalFn, useNow } from '@vueuse/core'
import { computed } from 'vue'
import type { Recording, Status } from '../api/types'
import { day, duration, timeOfDay } from '../lib/time'
import { useRecordings } from '../queries/recordings'

const { work } = defineProps<{ work?: Status['work'] }>()
const { data: recordings, error, isPending } = useRecordings()

interface Row {
  recording: Recording
  heading?: string
  time: string
  length?: string
}

function note(r: Recording): string | undefined {
  if (r.state === 'recording') return 'Being recorded'
  if (work?.recording === r.id) return `Transcribing ${Math.round((work.progress ?? 0) * 100)}%`
  switch (r.transcript?.state) {
    case 'queued': return 'Waiting for its transcript'
    case 'running': return 'Transcribing'
    case 'failed': return 'Transcript failed'
    case 'done': return undefined
    default: return 'No transcript'
  }
}

const now = useNow({ scheduler: (tick) => useIntervalFn(tick, 60_000) })
/** When today began. Writing all dates takes a moment, so it is only done again when a recording or the day changes. */
const today = computed(() => new Date(now.value).setHours(0, 0, 0, 0))
const rows = computed<Row[]>(() => {
  let last: string | undefined
  return (recordings.value ?? []).map((r) => {
    const heading = day(r.startedAt, r.timeZone, today.value)
    const row: Row = {
      recording: r,
      heading: heading === last ? undefined : heading,
      time: timeOfDay(r.startedAt, r.timeZone, 0, false),
      length: duration(r.startedAt, r.endedAt)
    }
    last = heading
    return row
  })
})
/** Only what can be seen is drawn, and that has to be decided once. */
const virtualize = { estimateSize: 64, getItemKey: (index: number) => rows.value[index]?.recording.id ?? index }
</script>

<template>
  <p v-if="error && !recordings" class="p-4 text-sm text-error">{{ error.message }}</p>
  <div v-else-if="isPending" class="space-y-3 p-4"><USkeleton v-for="n in 4" :key="n" class="h-10" /></div>
  <p v-else-if="!rows.length" class="p-4 text-sm text-muted">
    No recordings yet. Calls in your chosen apps are recorded by themselves; press Record for anything else.
  </p>
  <UScrollArea v-else v-slot="{ item }" as="nav" aria-label="Recordings" :items="rows" :virtualize="virtualize" class="min-h-0 flex-1">
    <h2 v-if="item.heading" class="px-4 pt-4 pb-1 text-sm font-semibold text-muted">{{ item.heading }}</h2>
    <RouterLink
      :to="{ name: 'recording', params: { id: item.recording.id } }" active-class="bg-elevated"
      class="mx-2 block rounded-md px-2 py-2 text-sm -outline-offset-2 outline-primary hover:bg-elevated/60 focus-visible:outline-2"
    >
      <span class="flex items-baseline gap-2">
        <span class="min-w-0 flex-1 truncate font-medium text-highlighted">{{ item.recording.title }}</span>
        <span class="text-muted tabular-nums">{{ item.time }}</span>
      </span>
      <span class="flex gap-2 text-muted">
        <span class="tabular-nums">{{ item.length }}</span>
        <span class="min-w-0 flex-1 truncate text-right" :class="{ 'text-error': item.recording.transcript?.state === 'failed' }">{{ note(item.recording) }}</span>
      </span>
    </RouterLink>
  </UScrollArea>
</template>
