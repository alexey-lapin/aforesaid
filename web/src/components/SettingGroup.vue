<script setup lang="ts">
import { useId } from 'vue'

/** Rows of a section that belong together. */
defineProps<{ title: string }>()
const id = useId()
</script>

<template>
  <section :aria-labelledby="id" class="py-4">
    <div class="flex min-h-8 flex-wrap items-center justify-between gap-x-4 gap-y-2">
      <h3 :id="id" class="text-sm font-semibold text-highlighted">{{ title }}</h3>
      <slot name="action" />
    </div>
    <div class="divide-y divide-default"><slot /></div>
  </section>
</template>
