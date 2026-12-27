<script setup lang="ts">
import { useId } from 'vue'

defineProps<{ title: string; description?: string }>()
const id = useId()
</script>

<template>
  <section :aria-labelledby="id" class="space-y-1">
    <h2 :id="id" class="text-lg font-semibold text-highlighted">{{ title }}</h2>
    <p v-if="description" class="max-w-prose text-sm text-muted">{{ description }}</p>
    <div class="divide-y divide-default pt-1"><slot /></div>
  </section>
</template>
