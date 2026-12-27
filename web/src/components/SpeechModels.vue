<script setup lang="ts">
import { computed } from 'vue'
import type { Status, StorageUse } from '../api/types'
import { size } from '../lib/size'
import { useDownloadModels, useShowFolder } from '../queries/settings'
import PageSection from './PageSection.vue'
import SettingRow from './SettingRow.vue'

const { use, work } = defineProps<{ use: StorageUse; work: Status['work'] }>()
const { mutate: show } = useShowFolder()
const { mutate: download, isLoading } = useDownloadModels()

const percent = computed(() => Math.round((work.progress ?? 0) * 100))
const left = computed(() => use.models.filter((m) => m.state !== 'installed').reduce((sum, m) => sum + m.fullBytes, 0))
const rows = computed(() => use.models.map((m) => ({
  title: m.purpose,
  ...{
    installed: { description: `${m.name}, ${size(m.bytes)}`, badge: { label: 'Installed' } },
    incomplete: { description: `${m.name}, ${size(m.bytes)} of ${size(m.fullBytes)}`, badge: { label: 'Incomplete', color: 'warning' as const } },
    missing: { description: `${m.name}, ${size(m.fullBytes)}`, badge: { label: 'Not installed', color: 'warning' as const } }
  }[m.state]
})))
</script>

<template>
  <PageSection title="Speech models" description="They run on this computer. Recording works without them.">
    <template v-if="left && work.models !== 'downloading'" #action>
      <UButton :label="`Download ${size(left)}`" :loading="isLoading" @click="download()" />
    </template>
    <div v-if="work.models === 'downloading'" class="space-y-2 py-3 text-sm">
      <p>Downloading, {{ percent }}%</p>
      <UProgress :model-value="percent" size="sm" />
    </div>
    <SettingRow v-for="row in rows" :key="row.title" v-bind="row" />
    <SettingRow title="Folder" :description="use.modelsFolder">
      <UButton label="Show in Finder" aria-label="Show the models in Finder" color="neutral" variant="outline" @click="show({ folder: 'models' })" />
    </SettingRow>
  </PageSection>
</template>
