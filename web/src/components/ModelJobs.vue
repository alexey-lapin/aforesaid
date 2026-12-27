<script setup lang="ts">
import { computed } from 'vue'
import type { SpeechChoice, StorageUse } from '../api/types'
import { SPEECH } from '../lib/speech'
import SettingGroup from './SettingGroup.vue'
import SettingRow from './SettingRow.vue'

/** `live`: live text is on. Without it, there is nothing by which "Automatic" could decide. */
const { models, speech, live } = defineProps<{ models: StorageUse['models']; speech: SpeechChoice; live: boolean }>()
const emit = defineEmits<{ choose: [speech: SpeechChoice] }>()

const hasParakeet = computed(() => models.some((m) => m.id === 'parakeet' && m.state === 'installed'))
const choices = computed(() => SPEECH.map((c) => (c.value === 'parakeet' && !hasParakeet.value ? { ...c, disabled: true, description: 'Not downloaded' } : c)))
const explained = computed(() => {
  if (speech === 'gigaam') return 'For every call'
  if (speech === 'parakeet') return hasParakeet.value ? 'For every call, in any language' : 'It is missing. Download it below, or choose another model.'
  if (!live) return 'GigaAM v4 while live text is off'
  if (!hasParakeet.value) return 'GigaAM v4 for now. Download Parakeet Ultra below for group calls that are mostly in English.'
  return 'Parakeet Ultra if the live text shows several people taking turns, mostly in English. Otherwise GigaAM v4.'
})

const during = [{ title: 'Live text', id: 'gigaam' }, { title: 'Who is speaking', id: 'live-speakers' }]
const after = [{ title: 'Who is speaking', id: 'speakers' }, { title: 'Names suggested by voice', id: 'voices' }]
function used(id: string) {
  const model = models.find((m) => m.id === id)
  return { name: model?.name, badge: model && model.state !== 'installed' ? { label: 'Not downloaded', color: 'warning' as const } : undefined }
}
</script>

<template>
  <SettingGroup title="During a call">
    <SettingRow v-for="job in during" :key="job.id" :title="job.title" :badge="used(job.id).badge">
      <span class="text-sm text-toned">{{ used(job.id).name }}</span>
    </SettingRow>
  </SettingGroup>
  <SettingGroup title="After a call">
    <SettingRow title="Your words" :badge="used('gigaam').badge">
      <span class="text-sm text-toned">{{ used('gigaam').name }}</span>
    </SettingRow>
    <SettingRow v-slot="{ describedBy }" title="The others’ words" :description="explained" stacks>
      <USelect
        :model-value="speech" :items="choices" aria-label="The others’ words after a call" :aria-describedby="describedBy" class="w-40 shrink-0"
        @update:model-value="emit('choose', $event as SpeechChoice)"
      />
    </SettingRow>
    <SettingRow v-for="job in after" :key="job.id" :title="job.title" :badge="used(job.id).badge">
      <span class="text-sm text-toned">{{ used(job.id).name }}</span>
    </SettingRow>
  </SettingGroup>
</template>
