<script setup lang="ts">
import { computed, watch } from 'vue'
import type { Status, StorageUse } from '../api/types'
import { size } from '../lib/size'
import { useDownloadModels, useRemoveModel, useShowFolder, useStorage } from '../queries/settings'
import SettingGroup from './SettingGroup.vue'
import SettingRow from './SettingRow.vue'

type Model = StorageUse['models'][number]
const { work } = defineProps<{ work: Status['work'] }>()
const { data: use, error, refetch } = useStorage()
watch(() => [...work.downloading, ...work.toDownload].join(), () => refetch())
const { mutate: show } = useShowFolder()
const { mutate: download, isLoading: isAsking } = useDownloadModels()
const { mutate: remove, isLoading: isRemoving } = useRemoveModel()

const percent = computed(() => Math.round((work.progress ?? 0) * 100))
const left = computed(() => (use.value?.models ?? []).filter((m) => !m.isOptional && m.state !== 'installed').reduce((sum, m) => sum + m.fullBytes, 0))
/** All that are fetched together share one number. */
const progress = computed(() => {
  if (work.downloading.length) return `Checking and downloading, ${percent.value}%`
  return work.toDownload.length ? 'Waiting for the work before it' : undefined
})

function badge(m: Model) {
  if (work.downloading.includes(m.id)) return { label: 'In progress', color: 'primary' as const }
  if (work.toDownload.includes(m.id)) return { label: 'Waiting' }
  if (m.state === 'incomplete') return { label: 'Incomplete', color: 'warning' as const }
  if (m.state === 'missing') return m.isOptional ? { label: 'Optional' } : { label: 'Not downloaded', color: 'warning' as const }
  return undefined
}
const isBusy = (m: Model) => work.downloading.includes(m.id) || work.toDownload.includes(m.id)
</script>

<template>
  <SettingGroup title="Downloads">
    <template v-if="use && !progress" #action>
      <UButton v-if="left" :label="`Download ${size(left)}`" size="sm" :loading="isAsking" @click="download(undefined)" />
      <UButton v-else label="Check and repair" size="sm" color="neutral" variant="outline" :loading="isAsking" @click="download(undefined)" />
    </template>
    <p v-if="error" class="py-3 text-sm text-error">{{ error.message }}</p>
    <p v-if="work.problem" class="py-3 text-sm text-error">{{ work.problem }}</p>
    <div v-if="progress" class="space-y-2 py-3 text-sm">
      <p>{{ progress }}</p>
      <UProgress v-if="work.downloading.length" :model-value="percent" size="sm" />
    </div>
    <SettingRow
      v-for="m in use?.models" :key="m.id" :title="m.name" :badge="badge(m)"
      :description="`${m.purpose}, ${m.state === 'incomplete' ? `${size(m.bytes)} of ` : ''}${size(m.fullBytes)}`"
    >
      <template v-if="m.isOptional && !isBusy(m)">
        <UButton v-if="m.state !== 'installed'" label="Download" :aria-label="`Download ${m.name}`" color="neutral" variant="outline" :loading="isAsking" @click="download(m.id)" />
        <UButton v-if="m.state !== 'missing'" label="Remove" :aria-label="`Remove ${m.name}`" color="neutral" variant="ghost" :loading="isRemoving" @click="remove(m.id)" />
      </template>
    </SettingRow>
    <SettingRow v-if="use" title="Folder" :description="use.modelsFolder">
      <UButton label="Show in Finder" aria-label="Show the models in Finder" color="neutral" variant="outline" @click="show({ folder: 'models' })" />
    </SettingRow>
  </SettingGroup>
</template>
