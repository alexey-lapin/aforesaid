<script setup lang="ts">
import { computed } from 'vue'
import type { Status } from '../api/types'
import { day, timeOfDay } from '../lib/time'
import { useCancelTranscript, useRecordings, useTranscribe } from '../queries/recordings'
import { useDownloadModels } from '../queries/settings'
import PageSection from './PageSection.vue'
import SettingRow from './SettingRow.vue'

const { work } = defineProps<{ work: Status['work'] }>()
const { data: recordings } = useRecordings()
const { mutate: transcribe } = useTranscribe()
const { mutate: cancel } = useCancelTranscript()
const { mutate: download } = useDownloadModels()

const percent = computed(() => Math.round((work.progress ?? 0) * 100))
const rows = computed(() =>
  (recordings.value ?? []).flatMap((r) => {
    const title = `${r.title}, ${day(r.startedAt, r.timeZone)} ${timeOfDay(r.startedAt, r.timeZone, 0, false)}`
    if (work.recording === r.id) return [{ id: r.id, title, text: `Being made, ${percent.value}%`, failed: false }]
    if (work.queued.includes(r.id)) return [{ id: r.id, title, text: 'Waiting', failed: false }]
    if (r.transcript?.state === 'failed') return [{ id: r.id, title, text: r.transcript.problem ?? 'Failed', failed: true }]
    return []
  })
)
</script>

<template>
  <PageSection title="Transcripts">
    <SettingRow v-if="work.models === 'missing'" title="The speech models are missing" description="A download of 890 MB, once. Recording works without them.">
      <UButton label="Download" @click="download()" />
    </SettingRow>
    <div v-else-if="work.models === 'downloading'" class="space-y-2 py-3">
      <p>Downloading the speech models, {{ percent }}%</p>
      <UProgress :model-value="percent" size="sm" />
    </div>
    <p v-if="work.problem" class="py-3 text-sm text-error">{{ work.problem }}</p>
    <SettingRow v-for="row in rows" :key="row.id" :title="row.title" :description="row.text">
      <UButton v-if="row.failed" label="Try again" :aria-label="`Try again: ${row.title}`" color="neutral" variant="outline" @click="transcribe(row.id)" />
      <UButton v-else label="Cancel" :aria-label="`Cancel: ${row.title}`" color="neutral" variant="ghost" @click="cancel(row.id)" />
    </SettingRow>
    <p v-if="!rows.length && work.models === 'ready'" class="py-3 text-muted">Nothing is waiting, and nothing has failed.</p>
  </PageSection>
</template>
