<script setup lang="ts">
/** `badge` is a state that is not already visible in the control beside it. */
defineProps<{ title: string; description?: string; badge?: { label: string; color?: 'neutral' | 'warning' | 'error' | 'primary' } }>()
</script>

<template>
  <div class="flex items-center gap-4 py-3">
    <div class="min-w-0 flex-1">
      <p class="flex flex-wrap items-center gap-x-2 gap-y-1 text-sm font-medium text-highlighted">
        {{ title }}
        <UBadge v-if="badge" :label="badge.label" :color="badge.color ?? 'neutral'" variant="subtle" size="sm" class="rounded-full" />
      </p>
      <p v-if="description" class="mt-0.5 text-sm break-words text-muted">{{ description }}</p>
    </div>
    <slot />
  </div>
</template>
