<script setup lang="ts">
import { useIntervalFn, useNow } from '@vueuse/core'
import { computed } from 'vue'
import CurrentRecording from '../components/CurrentRecording.vue'
import FirstSteps from '../components/FirstSteps.vue'
import LatestRecording from '../components/LatestRecording.vue'
import WeekView from '../components/WeekView.vue'
import { useRecordings, useStatus } from '../queries/recordings'

const now = useNow({ scheduler: (tick) => useIntervalFn(tick, 60_000) })
const { data: status } = useStatus()
const { data: recordings, error } = useRecordings()

const latest = computed(() => recordings.value?.find((r) => r.state === 'recorded' || r.state === 'interrupted'))
/** Older ones are on the Status page. They must not stay here for good. */
const failed = computed(() => {
  const weekAgo = now.value.getTime() - 7 * 86_400_000
  return recordings.value?.find((r) => r.transcript?.state === 'failed' && Date.parse(r.startedAt) > weekAgo)
})
</script>

<template>
  <UDashboardPanel id="overview">
    <template #header><UDashboardNavbar title="Overview" /></template>
    <template #body>
      <div class="mx-auto w-full max-w-4xl space-y-10 sm:py-4">
        <p v-if="error && !recordings" class="text-error">{{ error.message }}</p>
        <template v-else-if="recordings && status">
          <CurrentRecording v-if="status.recording" :recording="status.recording" :state="status.state" :live="status.live" />
          <LatestRecording v-if="latest" :key="latest.id" :recording="latest" :work="status.work" :quiet="!!status.recording" />
          <div v-if="recordings.length && (failed || status.work.models === 'missing')" class="space-y-2 text-sm">
            <p v-if="failed" class="flex gap-2 text-alert">
              <UIcon name="i-lucide-circle-alert" class="mt-0.5 size-4 shrink-0" />
              <span>The transcript of <ULink :to="{ name: 'recording', params: { id: failed.id } }" class="font-medium text-alert underline">{{ failed.title }}</ULink> failed.</span>
            </p>
            <p v-if="status.work.models === 'missing'" class="flex gap-2 text-toned">
              <UIcon name="i-lucide-download" class="mt-0.5 size-4 shrink-0" />
              <span>Transcripts need the speech models. <ULink to="/settings" class="text-highlighted underline">Download them in Settings</ULink></span>
            </p>
          </div>
          <WeekView v-if="recordings.length" :recordings="recordings" />
          <FirstSteps v-else-if="!status.recording" :status="status" />
        </template>
      </div>
    </template>
  </UDashboardPanel>
</template>
