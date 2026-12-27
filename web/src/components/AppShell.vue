<script setup lang="ts">
import type { NavigationMenuItem } from '@nuxt/ui'
import { useQueryCache } from '@pinia/colada'
import { useDocumentVisibility, useIntervalFn } from '@vueuse/core'
import { watch } from 'vue'
import { useRoute } from 'vue-router'
import { keys } from '../queries/keys'
import { useStatus } from '../queries/recordings'
import AutomaticSwitch from './AutomaticSwitch.vue'
import AboutApp from './AboutApp.vue'
import RecorderControls from './RecorderControls.vue'
import RecordingList from './RecordingList.vue'
import SearchField from './SearchField.vue'

const route = useRoute()
const { data: status, error, refetch } = useStatus()
const cache = useQueryCache()
const pages: NavigationMenuItem[] = [
  { label: 'People', icon: 'i-lucide-users', to: '/people' },
  { label: 'Status', icon: 'i-lucide-activity', to: '/status' },
  { label: 'Settings', icon: 'i-lucide-settings', to: '/settings' }
]

const visible = useDocumentVisibility()
useIntervalFn(() => {
  if (visible.value === 'visible') void refetch()
}, 2000)
watch(visible, (now) => {
  if (now === 'visible') void refetch()
})

/** The lists are only fetched when there is something new, also from the command line or another tab. */
watch(() => status.value?.changes, () => {
  for (const key of [keys.recordings, keys.speakers, keys.translations, keys.summaries, keys.search, keys.people]) void cache.invalidateQueries({ key })
})
</script>

<template>
  <UDashboardGroup storage="local" storage-key="aforesaid">
    <UDashboardSidebar resizable :min-size="16" :default-size="22" :max-size="35" :ui="{ body: 'p-0 gap-0', header: 'h-auto flex-col items-stretch gap-3 py-3', footer: 'border-t border-default' }">
      <template #header>
        <RouterLink to="/" class="flex items-center gap-2 self-start rounded-md font-semibold text-highlighted outline-offset-2 outline-primary focus-visible:outline-2">
          <img src="/icon.svg" alt="" class="size-6"> Aforesaid
        </RouterLink>
        <RecorderControls v-if="status" :status="status" class="w-full" />
        <USkeleton v-else class="h-9 w-full" />
      </template>
      <UAlert
        v-if="error" color="error" variant="soft" icon="i-lucide-unplug" :title="error.message" class="rounded-none"
        description="Start it again, then open this page from the menu bar."
      />
      <UAlert v-for="problem in status?.problems" :key="problem" color="warning" variant="soft" :title="problem" class="rounded-none" />
      <div class="px-4 py-1"><SearchField /></div>
      <RecordingList :work="status?.work" />
      <template #footer>
        <div class="w-full space-y-3 py-1">
          <AutomaticSwitch v-if="status" :status="status" />
          <UNavigationMenu :items="pages" orientation="vertical" aria-label="More pages" class="-mx-2.5" />
          <AboutApp />
        </div>
      </template>
    </UDashboardSidebar>
    <!-- Every recording gets a page of its own, so that nothing of the last one stays: sound, place, scrolling. -->
    <RouterView :key="route.path" />
  </UDashboardGroup>
</template>
