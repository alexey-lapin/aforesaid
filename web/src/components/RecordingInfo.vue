<script setup lang="ts">
import { computed, watch } from 'vue'
import type { Line, Recording, SoundPlan } from '../api/types'
import { planText, type Sound } from '../lib/keeping'
import type { Speakers } from '../lib/people'
import { size } from '../lib/size'
import { day, duration, timeOfDay } from '../lib/time'
import { useChangeRecording, useFiles } from '../queries/recordings'
import { useShowFolder } from '../queries/settings'
import PageSection from './PageSection.vue'
import RecordingSpeakers from './RecordingSpeakers.vue'
import SettingRow from './SettingRow.vue'

/** `changes` is another number when something on the disk has changed. */
const { recording, changes } = defineProps<{ recording: Recording; changes?: number; lines: Line[]; speakers: Speakers }>()
const emit = defineEmits<{ name: [speaker: string] }>()
const { data: info, error, refetch } = useFiles(() => recording.id)
const { mutate: change } = useChangeRecording()
const { mutate: show } = useShowFolder()
watch(() => changes, () => refetch())

const sound = computed(() => {
  const files = info.value
  if (!files) return []
  const bytes = (kind: string) => files.files.filter((f) => f.kind === kind).reduce((sum, f) => sum + f.bytes, 0)
  const row = (name: Sound, title: string, kind: string, plan: SoundPlan, isKept: boolean) => ({
    name, title, isKept, isGone: plan.state === 'deleted',
    description: [bytes(kind) ? size(bytes(kind)) : '', planText(plan, recording.timeZone)].filter(Boolean).join('. ')
  })
  return [
    row('originals', 'Original tracks', 'original', files.originals, recording.keepOriginals === true),
    row('merged', 'Merged sound', 'merged', files.merged, recording.keepMerged === true)
  ]
})
function keep(name: Sound, on: boolean) {
  change({ id: recording.id, change: name === 'originals' ? { keepOriginals: on } : { keepMerged: on } })
}
const when = computed(() => {
  const time = (at: string) => timeOfDay(at, recording.timeZone)
  const start = `${day(recording.startedAt, recording.timeZone)}, ${time(recording.startedAt)}`
  return recording.endedAt ? `${start} to ${time(recording.endedAt)}, ${duration(recording.startedAt, recording.endedAt)} long` : start
})
</script>

<template>
  <div class="min-h-0 flex-1 overflow-y-auto">
    <div class="mx-auto w-full max-w-2xl space-y-6 p-4 sm:p-6">
      <p v-if="error" class="text-error">{{ error.message }}</p>
      <RecordingSpeakers v-if="lines.length" :lines="lines" :speakers="speakers" @name="emit('name', $event)" />
      <PageSection title="Sound" description="Keep excludes this recording from cleaning up. Without it, old sound goes as set in Settings.">
        <SettingRow v-for="row in sound" :key="row.name" :title="row.title" :description="row.description">
          <UCheckbox
            v-if="!row.isGone" :model-value="row.isKept" label="Keep" :aria-label="`Keep: ${row.title}`"
            @update:model-value="keep(row.name, $event === true)"
          />
        </SettingRow>
      </PageSection>
      <PageSection v-if="info?.speech" title="Transcript">
        <SettingRow title="Your words" description="GigaAM v4" />
        <SettingRow title="The others’ words" :description="info.speech" />
      </PageSection>
      <PageSection title="Recording">
        <SettingRow v-if="recording.titleFrom === 'summary'" title="Title from the summary" description="Another summary can change it, unless you keep it.">
          <UButton label="Keep title" color="neutral" variant="outline" @click="change({ id: recording.id, change: { title: recording.title, titleBefore: recording.title } })" />
        </SettingRow>
        <SettingRow title="Time" :description="when" />
        <SettingRow v-if="info" title="Folder" :description="info.folder">
          <UButton label="Show in Finder" color="neutral" variant="outline" @click="show({ folder: 'recording', id: recording.id })" />
        </SettingRow>
      </PageSection>
      <PageSection v-if="info" title="Files">
        <dl class="py-2">
          <div v-for="file in info.files" :key="file.name" class="flex justify-between gap-4 py-1.5 text-sm">
            <dt class="min-w-0 truncate text-toned">{{ file.name }}</dt>
            <dd class="shrink-0 text-muted tabular-nums">{{ size(file.bytes) }}</dd>
          </div>
        </dl>
      </PageSection>
    </div>
  </div>
</template>
