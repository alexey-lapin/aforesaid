<script setup lang="ts">
defineProps<{ title: string; description?: string }>()
</script>

<template>
  <div class="flex items-center gap-4 py-3">
    <div class="min-w-0 flex-1">
      <p class="font-medium text-highlighted">{{ title }}</p>
      <p v-if="description" class="text-sm break-words text-muted">{{ description }}</p>
    </div>
    <slot />
  </div>
</template>
