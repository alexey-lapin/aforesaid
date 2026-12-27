<script setup lang="ts">
import RecordingCheck from '../components/RecordingCheck.vue'
import StorageOverview from '../components/StorageOverview.vue'
import TranscriptWork from '../components/TranscriptWork.vue'
import { useStatus } from '../queries/recordings'

const { data: status } = useStatus()
</script>

<template>
  <UDashboardPanel id="status">
    <template #header><UDashboardNavbar title="Status" /></template>
    <template #body>
      <div class="mx-auto w-full max-w-2xl space-y-10 py-2">
        <TranscriptWork v-if="status" :work="status.work" />
        <RecordingCheck />
        <StorageOverview v-if="status" :changes="`${status.changes} ${status.work.models}`" :downloading="status.work.models === 'downloading'" />
      </div>
    </template>
  </UDashboardPanel>
</template>
