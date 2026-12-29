<script setup lang="ts">
import { useIntervalFn, useNow } from '@vueuse/core'
import { computed, useId } from 'vue'
import type { Status } from '../api/types'
import { clock } from '../lib/time'
import { useControl, useStart } from '../queries/recordings'

const { status } = defineProps<{ status: Status }>()

const now = useNow({ scheduler: (tick) => useIntervalFn(tick, 1000) })
const { mutate: start, isLoading: starting } = useStart()
const { mutate: control, isLoading: changing } = useControl()

const calls = computed(() => status.apps.filter((app) => app.inCall))
const text = computed(() => {
  switch (status.state) {
    case 'recording': return 'Recording'
    case 'paused': return 'Paused'
    case 'starting': return 'Starting'
  }
  if (calls.value.length) return `In a call: ${calls.value.map((app) => app.name).join(', ')}`
  if (status.state === 'waiting') return 'Waiting for a call'
  return status.automatic && !status.suspendedUntil ? 'No app is chosen' : 'Automatic recording is off'
})
const chosen = computed(() => status.apps.filter((app) => app.automatic))
const recording = computed(() => (status.state === 'recording' || status.state === 'paused' ? status.recording : undefined))
const since = computed(() => recording.value && clock((now.value.getTime() - Date.parse(recording.value.startedAt)) / 1000))

const names = computed(() => new Intl.ListFormat('en-GB', { type: 'conjunction' }).format(chosen.value.map((app) => app.name)))
const id = useId()

function send(action: 'stop' | 'pause' | 'resume') {
  if (recording.value) control({ action, id: recording.value.id })
}
</script>

<template>
  <section aria-label="Recorder" class="flex flex-wrap items-center gap-2">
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
    <div v-else class="w-full space-y-2">
      <UButton
        v-for="app in calls" :key="app.id" :label="`Record ${app.name} call`" block :disabled="status.state === 'starting' || starting"
        @click="start({ app: app.id, inCall: true })"
      />
      <UButton
        v-if="!calls.some((app) => app.automatic)" :label="chosen.length ? 'Record' : 'Record microphone'" block color="neutral" variant="outline"
        :disabled="status.state === 'starting' || starting" :aria-describedby="chosen.length ? id : undefined" @click="start({ chosen: chosen.map((app) => app.id) })"
      />
      <p v-if="chosen.length && !calls.some((app) => app.automatic)" :id="id" class="text-sm text-muted">Records you and {{ names }}</p>
    </div>
  </section>
</template>
