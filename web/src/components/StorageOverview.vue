<script setup lang="ts">
import { watch } from 'vue'
import type { StorageUse } from '../api/types'
import { size } from '../lib/size'
import { useShowFolder, useStorage } from '../queries/settings'
import PageSection from './PageSection.vue'
import SettingRow from './SettingRow.vue'

/** `changes` is another number when something on the disk has changed. */
const { changes } = defineProps<{ changes: string }>()
const { data: use, error, refetch } = useStorage()
const { mutate: show } = useShowFolder()
watch(() => changes, () => refetch())

function state(model: StorageUse['models'][number]): string {
  switch (model.state) {
    case 'installed': return `Installed, ${size(model.bytes)}`
    case 'incomplete': return `Incomplete, ${size(model.bytes)} of ${size(model.fullBytes)}`
    default: return `Not installed, ${size(model.fullBytes)} to download`
  }
}
</script>

<template>
  <PageSection title="Space on this Mac" :description="use && `${size(use.freeBytes)} free`">
    <p v-if="error" class="py-3 text-sm text-error">{{ error.message }}</p>
    <template v-else-if="use">
      <SettingRow v-for="model in use.models" :key="model.name" :title="`${model.purpose}: ${model.name}`" :description="state(model)" />
      <SettingRow title="Folder of the models" :description="use.modelsFolder">
        <UButton label="Show in Finder" aria-label="Show the models in Finder" color="neutral" variant="outline" @click="show('models')" />
      </SettingRow>
      <SettingRow
        :title="use.recordings === 1 ? '1 recording' : `${use.recordings} recordings`"
        :description="`Sound ${size(use.soundBytes)}, text ${size(use.textBytes)}`"
      />
      <SettingRow title="Folder of the recordings" :description="use.recordingsFolder">
        <UButton label="Show in Finder" aria-label="Show the recordings in Finder" color="neutral" variant="outline" @click="show('recordings')" />
      </SettingRow>
    </template>
  </PageSection>
</template>
