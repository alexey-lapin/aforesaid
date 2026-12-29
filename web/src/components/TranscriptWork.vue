<script setup lang="ts">
import { computed } from 'vue'
import type { Status } from '../api/types'
import { day, timeOfDay } from '../lib/time'
import { useCancelTranscript, useRecordings, useTranscribe } from '../queries/recordings'
import PageSection from './PageSection.vue'
import SettingRow from './SettingRow.vue'

const { work } = defineProps<{ work: Status['work'] }>()
const { data: recordings } = useRecordings()
const { mutate: transcribe } = useTranscribe()
const { mutate: cancel } = useCancelTranscript()

const percent = computed(() => Math.round((work.progress ?? 0) * 100))
interface Row { id: string; title: string; text?: string; badge: { label: string; color?: 'primary' | 'error' }; failed: boolean }
const rows = computed(() =>
  (recordings.value ?? []).flatMap((r): Row[] => {
    const hasFailed = r.transcript?.state === 'failed'
    if (work.recording !== r.id && !work.queued.includes(r.id) && !hasFailed) return [] // before the date, because these are nearly all
    const title = `${r.title}, ${day(r.startedAt, r.timeZone)} ${timeOfDay(r.startedAt, r.timeZone, 0, false)}`
    if (work.recording === r.id) return [{ id: r.id, title, text: `${percent.value}%`, badge: { label: 'Being made', color: 'primary' }, failed: false }]
    if (work.queued.includes(r.id)) return [{ id: r.id, title, badge: { label: 'Waiting' }, failed: false }]
    return [{ id: r.id, title, text: r.transcript?.problem, badge: { label: 'Failed', color: 'error' }, failed: true }]
  })
)
</script>

<template>
  <PageSection title="Transcripts">
    <p v-if="work.problem" class="py-3 text-sm text-error">{{ work.problem }}</p>
    <p v-if="work.models === 'missing' && work.queued.length" class="py-3 text-sm text-toned">
      The speech models are missing. <ULink to="/settings" class="text-primary underline">Download them in Settings</ULink>
    </p>
    <SettingRow v-for="row in rows" :key="row.id" :title="row.title" :description="row.text" :badge="row.badge">
      <UButton v-if="row.failed" label="Try again" :aria-label="`Try again: ${row.title}`" color="neutral" variant="outline" @click="transcribe({ id: row.id })" />
      <UButton v-else label="Cancel" :aria-label="`Cancel: ${row.title}`" color="neutral" variant="ghost" @click="cancel(row.id)" />
    </SettingRow>
    <p v-if="!rows.length" class="py-3 text-sm text-muted">Nothing is waiting, and nothing has failed.</p>
  </PageSection>
</template>
