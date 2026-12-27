<script setup lang="ts">
import { computed, watch } from 'vue'
import type { Recording } from '../api/types'
import { keepingText, type Sound } from '../lib/keeping'
import { size } from '../lib/size'
import { day, duration, timeOfDay } from '../lib/time'
import { useChangeRecording, useFiles } from '../queries/recordings'
import { useShowFolder } from '../queries/settings'
import PageSection from './PageSection.vue'
import SettingRow from './SettingRow.vue'

/** `changes` is another number when something on the disk has changed. */
const { recording, changes } = defineProps<{ recording: Recording; changes?: number }>()
const { data: info, error, refetch } = useFiles(() => recording.id)
const { mutate: change } = useChangeRecording()
const { mutate: show } = useShowFolder()
watch(() => changes, () => refetch())

const sound = computed(() => {
  const files = info.value
  if (!files) return []
  const bytes = (kind: string) => files.files.filter((f) => f.kind === kind).reduce((sum, f) => sum + f.bytes, 0)
  const row = (name: Sound, title: string, kind: string, goesAt: string | undefined, isKept: boolean, isGone: boolean) => ({
    name, title, isKept, isGone,
    description: [bytes(kind) ? size(bytes(kind)) : '', keepingText(name, recording, goesAt, files.hasGoodTranscript)].filter(Boolean).join('. ')
  })
  return [
    row('originals', 'Original tracks', 'original', files.originalsGoAt, recording.keepOriginals === true, Boolean(recording.originalsDeletedAt ?? recording.audioDeletedAt)),
    row('merged', 'Merged sound', 'merged', files.mergedGoesAt, recording.keepMerged === true, Boolean(recording.audioDeletedAt))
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
    <div class="mx-auto w-full max-w-2xl space-y-10 p-6">
      <p v-if="error" class="text-error">{{ error.message }}</p>
      <PageSection title="Sound" description="Keep excludes this recording from cleaning up. Without it, old sound goes as set in Settings.">
        <SettingRow v-for="row in sound" :key="row.name" :title="row.title" :description="row.description">
          <UCheckbox
            v-if="!row.isGone" :model-value="row.isKept" label="Keep" :aria-label="`Keep: ${row.title}`"
            @update:model-value="keep(row.name, $event === true)"
          />
        </SettingRow>
      </PageSection>
      <PageSection title="Recording">
        <SettingRow title="Time" :description="when" />
        <SettingRow v-if="info" title="Folder" :description="info.folder">
          <UButton label="Show in Finder" color="neutral" variant="outline" @click="show({ folder: 'recording', id: recording.id })" />
        </SettingRow>
      </PageSection>
      <PageSection v-if="info" title="Files">
        <dl>
          <div v-for="file in info.files" :key="file.name" class="flex justify-between gap-4 py-1.5 text-sm">
            <dt class="min-w-0 truncate text-toned">{{ file.name }}</dt>
            <dd class="shrink-0 text-muted tabular-nums">{{ size(file.bytes) }}</dd>
          </div>
        </dl>
      </PageSection>
    </div>
  </div>
</template>
