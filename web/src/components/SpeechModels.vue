<script setup lang="ts">
import type { SpeechChoice, Status } from '../api/types'
import ModelFiles from './ModelFiles.vue'
import ModelJobs from './ModelJobs.vue'
import PageSection from './PageSection.vue'

const { work, speech } = defineProps<{ work: Status['work']; speech: SpeechChoice }>()
const emit = defineEmits<{ choose: [speech: SpeechChoice] }>()
</script>

<template>
  <PageSection title="Models" description="They run on this computer. Recording works without them.">
    <ModelJobs :speech="speech" :has-parakeet="work.hasParakeet" @choose="emit('choose', $event)" />
    <ModelFiles :work="work" />
  </PageSection>
</template>
