<script setup lang="ts">
import { useId } from 'vue'

defineProps<{ title: string; description?: string }>()
const id = useId()
</script>

<template>
  <UCard as="section" :aria-labelledby="id" :ui="{ header: 'flex items-center gap-4', body: 'divide-y divide-default py-1 sm:py-1' }">
    <template #header>
      <div class="min-w-0 flex-1">
        <h2 :id="id" class="font-semibold text-highlighted">{{ title }}</h2>
        <p v-if="description" class="mt-1 max-w-prose text-sm text-muted">{{ description }}</p>
      </div>
      <slot name="action" />
    </template>
    <slot />
  </UCard>
</template>
