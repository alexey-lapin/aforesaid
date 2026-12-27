<script setup lang="ts">
import { watch } from 'vue'
import RecordingCheck from '../components/RecordingCheck.vue'
import SpeechModels from '../components/SpeechModels.vue'
import StorageOverview from '../components/StorageOverview.vue'
import TranscriptWork from '../components/TranscriptWork.vue'
import { useStatus } from '../queries/recordings'
import { useStorage } from '../queries/settings'

const { data: status } = useStatus()
const { data: use, error, refetch } = useStorage()
/** Something on the disk has changed. */
watch(() => status.value && `${status.value.changes} ${status.value.work.models}`, () => refetch())
</script>

<template>
  <UDashboardPanel id="status">
    <template #header><UDashboardNavbar title="Status" /></template>
    <template #body>
      <div class="mx-auto w-full max-w-2xl space-y-6">
        <TranscriptWork v-if="status" :work="status.work" />
        <RecordingCheck />
        <p v-if="error" class="text-sm text-error">{{ error.message }}</p>
        <template v-else-if="use && status">
          <SpeechModels :use="use" :work="status.work" />
          <StorageOverview :use="use" />
        </template>
      </div>
    </template>
  </UDashboardPanel>
</template>
