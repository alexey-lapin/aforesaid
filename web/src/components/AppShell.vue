<script setup lang="ts">
import { useQueryCache } from '@pinia/colada'
import { useDocumentVisibility, useIntervalFn } from '@vueuse/core'
import { computed, watch } from 'vue'
import { useRoute } from 'vue-router'
import { keys, useStatus } from '../queries/recordings'
import AutomaticSwitch from './AutomaticSwitch.vue'
import RecorderControls from './RecorderControls.vue'
import RecordingList from './RecordingList.vue'

const route = useRoute()
const { data: status, error, refetch } = useStatus()
const cache = useQueryCache()

const visible = useDocumentVisibility()
useIntervalFn(() => {
  if (visible.value === 'visible') void refetch()
}, 2000)
watch(visible, (now) => {
  if (now === 'visible') void refetch()
})

/** Whatever changes the list also changes this, so the list is only fetched when there is something new. */
const changes = computed(() => {
  const s = status.value
  return s && [s.state, s.recording?.id, s.work.recording, ...s.work.queued].join()
})
watch(changes, () => cache.invalidateQueries({ key: keys.recordings }))
</script>

<template>
  <UDashboardGroup storage="local" storage-key="aforesaid">
    <UDashboardSidebar resizable :min-size="16" :default-size="22" :max-size="35" :ui="{ body: 'p-0 gap-0', header: 'h-auto py-3' }">
      <template #header>
        <RecorderControls v-if="status" :status="status" class="w-full" />
        <USkeleton v-else class="h-9 w-full" />
      </template>
      <UAlert
        v-if="error" color="error" variant="soft" icon="i-lucide-unplug" :title="error.message" class="rounded-none"
        description="Start it again, then open this page from the menu bar."
      />
      <UAlert v-for="problem in status?.problems" :key="problem" color="warning" variant="soft" :title="problem" class="rounded-none" />
      <RecordingList :work="status?.work" />
      <template #footer><AutomaticSwitch v-if="status" :status="status" /></template>
    </UDashboardSidebar>
    <!-- Every recording gets a page of its own, so that nothing of the last one stays: sound, place, scrolling. -->
    <RouterView :key="route.path" />
  </UDashboardGroup>
</template>
