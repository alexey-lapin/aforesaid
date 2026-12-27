<script setup lang="ts">
import type { StorageUse } from '../api/types'
import { size } from '../lib/size'
import { useShowFolder } from '../queries/settings'
import PageSection from './PageSection.vue'
import SettingRow from './SettingRow.vue'

const { use } = defineProps<{ use: StorageUse }>()
const { mutate: show } = useShowFolder()
</script>

<template>
  <PageSection title="Storage" :description="`${size(use.freeBytes)} free on this computer`">
    <SettingRow :title="use.recordings === 1 ? '1 recording' : `${use.recordings} recordings`" :description="`Sound ${size(use.soundBytes)}, text ${size(use.textBytes)}`">
      <UButton to="/settings" label="How long to keep sound" color="neutral" variant="link" />
    </SettingRow>
    <SettingRow title="Folder" :description="use.recordingsFolder">
      <UButton label="Show in Finder" aria-label="Show the recordings in Finder" color="neutral" variant="outline" @click="show({ folder: 'recordings' })" />
    </SettingRow>
  </PageSection>
</template>
