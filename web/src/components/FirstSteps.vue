<script setup lang="ts">
import { computed } from 'vue'
import type { Status } from '../api/types'
import { size } from '../lib/size'
import { useDownloadModels, useStorage } from '../queries/settings'
import CallAppsSetting from './CallAppsSetting.vue'
import PageSection from './PageSection.vue'
import RecordingCheck from './RecordingCheck.vue'

const { status } = defineProps<{ status: Status }>()
const { data: use } = useStorage()
const { mutate: download, isLoading } = useDownloadModels()

const first = computed(() => {
  const call = status.apps.find((a) => a.inCall)
  if (call) return `A call is going on. Press “Record ${call.name} call” to record it.`
  if (!apps.value) return 'Choose the apps you make calls in. Without one, only your own voice is recorded.'
  if (!status.automatic) return 'Press Record when a call begins, or switch on “Record calls automatically”.'
  if (status.suspendedUntil) return 'Automatic recording is off for now. Press Record when a call begins.'
  return `Calls in ${apps.value} are recorded by themselves.`
})
const apps = computed(() => new Intl.ListFormat('en-GB', { type: 'disjunction' }).format(status.apps.filter((a) => a.automatic).map((a) => a.name)))
const left = computed(() => (use.value?.models ?? []).filter((m) => !m.isOptional).reduce((sum, m) => sum + m.missingBytes, 0))
/** The button stays, so that the keyboard does not lose its place. */
const isBusy = computed(() => isLoading.value || status.work.models === 'downloading' || status.work.models === 'waiting')
const percent = computed(() => Math.round((status.work.progress ?? 0) * 100))
</script>

<template>
  <div class="max-w-2xl space-y-6">
    <div>
      <h2 class="text-3xl font-semibold text-balance text-highlighted">Your first call will appear here</h2>
      <p class="mt-3 text-toned">{{ first }}</p>
    </div>
    <CallAppsSetting :apps="status.apps" :automatic="status.automatic && !status.suspendedUntil" />
    <RecordingCheck />
    <PageSection title="Speech models" description="They write down English and Russian, on this computer. Recording works without them.">
      <template #action>
        <UButton
          v-if="status.work.models !== 'ready'" :label="left ? `Download, ${size(left)}` : 'Download'" :aria-disabled="isBusy || undefined" class="aria-disabled:opacity-50"
          @click="isBusy || download(undefined)"
        />
      </template>
      <div class="py-3 text-sm text-muted">
        <template v-if="status.work.models === 'downloading'">
          <p class="flex justify-between gap-4"><span role="status">Getting and checking</span><span class="tabular-nums">{{ percent }}%</span></p>
          <UProgress :model-value="percent" size="sm" class="mt-2" />
        </template>
        <p v-else-if="status.work.models === 'waiting'" role="status">Waiting to download</p>
        <p v-else-if="status.work.models === 'ready'" class="flex items-center gap-2"><UIcon name="i-lucide-check" class="size-5 text-success" /> Ready</p>
        <p v-else>Without access to the internet, <ULink to="/settings" class="text-highlighted underline">add them from a folder in Settings</ULink>.</p>
        <p v-if="status.work.problem" role="alert" class="mt-2 text-alert">{{ status.work.problem }}</p>
      </div>
    </PageSection>
  </div>
</template>
