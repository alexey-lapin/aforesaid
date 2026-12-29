<script setup lang="ts">
import { watch } from 'vue'
import type { SpeechChoice, Status } from '../api/types'
import { useStorage } from '../queries/settings'
import ModelFiles from './ModelFiles.vue'
import ModelJobs from './ModelJobs.vue'
import PageSection from './PageSection.vue'

const { work, speech } = defineProps<{ work: Status['work']; speech: SpeechChoice; live: boolean; host?: string }>()
const emit = defineEmits<{ choose: [speech: SpeechChoice] }>()
const { data: use, error, refetch } = useStorage()
watch(() => [work.models, work.hasParakeet, ...work.downloading, ...work.toDownload].join(), () => refetch())
</script>

<template>
  <PageSection title="Models" description="Which model does what. They write down English and Russian on this computer, and recording works without them. Translation is done by macOS.">
    <p v-if="error" class="py-3 text-sm text-error">{{ error.message }}</p>
    <p v-if="work.models === 'missing'" class="py-3 text-sm text-warning">Download the needed models below to get live text and transcripts.</p>
    <template v-if="use">
      <ModelJobs :models="use.models" :speech="speech" :live="live" @choose="emit('choose', $event)" />
      <ModelFiles :use="use" :work="work" :host="host" />
    </template>
  </PageSection>
</template>
