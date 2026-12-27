<script setup lang="ts">
import { useId } from 'vue'

/** `badge` is a state that is not already visible in the control beside it. `stacks`: what is beside the text goes below it if there is little room. */
defineProps<{
  title: string
  description?: string
  badge?: { label: string; color?: 'neutral' | 'warning' | 'error' | 'primary' }
  stacks?: boolean
}>()
const id = useId()
</script>

<template>
  <div class="flex items-center gap-x-4 gap-y-2 py-3" :class="{ 'flex-wrap': stacks }">
    <div class="min-w-0 flex-1" :class="{ 'basis-52': stacks }">
      <p class="flex flex-wrap items-center gap-x-2 gap-y-1 text-sm font-medium text-highlighted">
        {{ title }}
        <UBadge v-if="badge" :label="badge.label" :color="badge.color ?? 'neutral'" variant="subtle" size="sm" class="rounded-full" />
      </p>
      <p v-if="description" :id="id" class="mt-0.5 text-sm break-words text-muted">{{ description }}</p>
    </div>
    <slot :described-by="description ? id : undefined" />
  </div>
</template>
