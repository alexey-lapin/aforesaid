<script setup lang="ts">
import { computed } from 'vue'
import { useLanguages } from '../queries/translations'

const { language } = defineProps<{ language?: string; label: string }>()
const emit = defineEmits<{ change: [language: string] }>()
const { data: languages } = useLanguages()

const NONE = 'none'
const items = computed(() => [
  { label: 'No translation', value: NONE },
  // What is there already comes first.
  ...(languages.value ?? []).toSorted((a, b) => Number(b.installed) - Number(a.installed))
    .map((l) => ({ label: l.name, value: l.id, description: l.installed ? undefined : 'macOS has to download it first' }))
])
</script>

<template>
  <USelectMenu
    :model-value="language ?? NONE" :items="items" value-key="value" :aria-label="label" icon="i-lucide-languages" :loading="!languages"
    :search-input="{ placeholder: 'Language' }" class="w-44" @update:model-value="emit('change', $event === NONE ? '' : $event)"
  />
</template>
