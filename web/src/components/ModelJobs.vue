<script setup lang="ts">
import { computed } from 'vue'
import type { SpeechChoice } from '../api/types'
import { SPEECH } from '../lib/speech'
import SettingGroup from './SettingGroup.vue'
import SettingRow from './SettingRow.vue'

const { speech, hasParakeet } = defineProps<{ speech: SpeechChoice; hasParakeet: boolean }>()
const emit = defineEmits<{ choose: [speech: SpeechChoice] }>()

const choices = computed(() => SPEECH.map((c) => (c.value === 'parakeet' && !hasParakeet ? { ...c, disabled: true, description: 'Not downloaded' } : c)))
const explained = computed(() => {
  if (speech !== 'automatic') return 'For every call'
  return hasParakeet
    ? 'Parakeet Ultra when several people take turns in English, otherwise GigaAM v4'
    : 'GigaAM v4. With Parakeet Ultra downloaded, that one when several people take turns in English'
})
const fixed = {
  before: [{ title: 'Text during a call', model: 'GigaAM v4' }, { title: 'Your words after a call', model: 'GigaAM v4' }],
  after: [
    { title: 'Who is speaking', model: 'Nemotron 3' },
    { title: 'Suggesting names by voice', model: 'WeSpeaker' },
    { title: 'Translation', model: 'macOS' }
  ]
}
</script>

<template>
  <SettingGroup title="Jobs">
    <SettingRow v-for="job in fixed.before" :key="job.title" :title="job.title">
      <UBadge :label="job.model" color="neutral" variant="soft" class="rounded-full" />
    </SettingRow>
    <SettingRow title="The others’ words after a call" :description="explained">
      <USelect
        :model-value="speech" :items="choices" aria-label="The others’ words after a call" class="w-40 shrink-0"
        @update:model-value="emit('choose', $event as SpeechChoice)"
      />
    </SettingRow>
    <SettingRow v-for="job in fixed.after" :key="job.title" :title="job.title">
      <UBadge :label="job.model" color="neutral" variant="soft" class="rounded-full" />
    </SettingRow>
  </SettingGroup>
</template>
