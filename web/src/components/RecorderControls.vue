<script setup lang="ts">
import { useIntervalFn, useNow } from '@vueuse/core'
import { computed } from 'vue'
import type { Status } from '../api/types'
import { clock } from '../lib/time'
import { useControl, useStart } from '../queries/recordings'

const { status } = defineProps<{ status: Status }>()

const now = useNow({ scheduler: (tick) => useIntervalFn(tick, 1000) })
const { mutate: start, isLoading: starting } = useStart()
const { mutate: control, isLoading: changing } = useControl()

const text = computed(() => {
  switch (status.state) {
    case 'recording': return 'Recording'
    case 'paused': return 'Paused'
    case 'starting': return 'Starting'
    case 'off': return 'Automatic recording is off'
    default: return 'Waiting for a call'
  }
})
const recording = computed(() => (status.state === 'recording' || status.state === 'paused' ? status.recording : undefined))
const since = computed(() => recording.value && clock((now.value.getTime() - Date.parse(recording.value.startedAt)) / 1000))

function send(action: 'stop' | 'pause' | 'resume') {
  if (recording.value) control({ action, id: recording.value.id })
}
</script>

<template>
  <section aria-label="Recorder" class="flex items-center gap-2">
    <span class="size-2.5 shrink-0 rounded-full" :class="status.state === 'recording' ? 'bg-error' : 'bg-accented'" />
    <div class="min-w-0 flex-1 text-sm">
      <p class="truncate font-medium text-highlighted" role="status">{{ text }}</p>
      <p v-if="recording" class="truncate text-muted tabular-nums">{{ since }}, {{ recording.title }}</p>
    </div>
    <template v-if="recording">
      <UButton
        v-if="status.state === 'recording'" icon="i-lucide-pause" aria-label="Pause" color="neutral" variant="ghost" :disabled="changing"
        @click="send('pause')"
      />
      <UButton v-else icon="i-lucide-circle-dot" aria-label="Resume" color="neutral" variant="ghost" :disabled="changing" @click="send('resume')" />
      <UButton icon="i-lucide-square" label="Stop" color="error" variant="soft" :disabled="changing" @click="send('stop')" />
    </template>
    <UButton v-else label="Record" color="neutral" variant="outline" :disabled="status.state === 'starting'" :loading="starting" @click="start()" />
  </section>
</template>
