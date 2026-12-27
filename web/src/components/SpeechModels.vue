<script setup lang="ts">
import { computed, watch } from 'vue'
import type { SpeechChoice, Status } from '../api/types'
import { size } from '../lib/size'
import { SPEECH } from '../lib/speech'
import { useDownloadModels, useRemoveModel, useShowFolder, useStorage } from '../queries/settings'
import PageSection from './PageSection.vue'
import SettingRow from './SettingRow.vue'

const { work, speech } = defineProps<{ work: Status['work']; speech: SpeechChoice }>()
const emit = defineEmits<{ choose: [speech: SpeechChoice] }>()
const { data: use, error, refetch } = useStorage()
watch(() => [...work.downloading, ...work.toDownload].join(), () => refetch())
const { mutate: show } = useShowFolder()
const { mutate: download, isLoading: isAsking } = useDownloadModels()
const { mutate: remove, isLoading: isRemoving } = useRemoveModel()

const percent = computed(() => Math.round((work.progress ?? 0) * 100))
const needed = computed(() => use.value?.models.filter((m) => !m.isOptional) ?? [])
const optional = computed(() => use.value?.models.filter((m) => m.isOptional) ?? [])
const left = computed(() => needed.value.filter((m) => m.state !== 'installed').reduce((sum, m) => sum + m.fullBytes, 0))
/** `progress` can also be about the optional one. */
const isGettingNeeded = computed(() => needed.value.some((m) => work.downloading.includes(m.id)))
const choices = computed(() => SPEECH.map((c) => ({ ...c, disabled: c.value === 'parakeet' && !work.hasParakeet })))
const rows = computed(() => needed.value.map((m) => ({
  title: m.purpose,
  ...{
    installed: { description: `${m.name}, ${size(m.bytes)}` },
    incomplete: { description: `${m.name}, ${size(m.bytes)} of ${size(m.fullBytes)}`, badge: { label: 'Incomplete', color: 'warning' as const } },
    missing: { description: `${m.name}, ${size(m.fullBytes)}`, badge: { label: 'Not installed', color: 'warning' as const } }
  }[m.state]
})))
</script>

<template>
  <PageSection title="Models" description="What does which job. All of them run on this computer. Recording works without them.">
    <template v-if="use && work.models !== 'downloading'" #action>
      <UButton v-if="left" :label="`Download ${size(left)}`" :loading="isAsking" @click="download(undefined)" />
      <UButton v-else label="Check and repair" color="neutral" variant="outline" :loading="isAsking" @click="download(undefined)" />
    </template>
    <p v-if="error" class="py-3 text-sm text-error">{{ error.message }}</p>
    <p v-if="work.problem" class="py-3 text-sm text-error">{{ work.problem }}</p>
    <div v-if="work.models === 'downloading'" class="space-y-2 py-3 text-sm">
      <p>{{ isGettingNeeded ? `Checking and downloading, ${percent}%` : 'Waiting for the work before it' }}</p>
      <UProgress v-if="isGettingNeeded" :model-value="percent" size="sm" />
    </div>
    <SettingRow
      title="Text after a call"
      description="Your own words are always written by GigaAM v4. For the others, Automatic uses Parakeet Ultra if it is installed and the live text shows several people taking turns in English. Otherwise it uses GigaAM v4."
    >
      <USelect
        :model-value="speech" :items="choices" aria-label="Text after a call" class="w-40 shrink-0"
        @update:model-value="emit('choose', $event as SpeechChoice)"
      />
    </SettingRow>
    <SettingRow
      v-for="m in optional" :key="m.id" :title="m.name"
      :description="m.state === 'installed' ? `Optional, ${size(m.bytes)}` : `Optional. Misses fewer words in group calls in English. ${size(m.fullBytes)}`"
      :badge="m.state === 'incomplete' ? { label: 'Incomplete', color: 'warning' } : undefined"
    >
      <span v-if="work.downloading.includes(m.id)" class="shrink-0 text-sm text-muted tabular-nums">Downloading, {{ percent }}%</span>
      <span v-else-if="work.toDownload.includes(m.id)" class="shrink-0 text-sm text-muted">Waiting</span>
      <template v-else>
        <UButton :label="m.state === 'installed' ? 'Check' : 'Download'" :aria-label="`${m.state === 'installed' ? 'Check and repair' : 'Download'} ${m.name}`" color="neutral" variant="outline" :loading="isAsking" @click="download(m.id)" />
        <UButton v-if="m.state !== 'missing'" label="Remove" :aria-label="`Remove ${m.name}`" color="neutral" variant="ghost" :loading="isRemoving" @click="remove(m.id)" />
      </template>
    </SettingRow>
    <SettingRow v-for="row in rows" :key="row.title" v-bind="row" />
    <SettingRow title="Translation" description="Built into macOS, which downloads each language once" />
    <SettingRow v-if="use" title="Folder" :description="use.modelsFolder">
      <UButton label="Show in Finder" aria-label="Show the models in Finder" color="neutral" variant="outline" @click="show({ folder: 'models' })" />
    </SettingRow>
  </PageSection>
</template>
