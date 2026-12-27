<script setup lang="ts">
defineProps<{ problem?: string }>()
</script>

<template>
  <main class="grid min-h-dvh place-items-center p-6">
    <div class="max-w-md space-y-3">
      <h1 class="text-2xl font-semibold text-highlighted">Open this page from the menu bar</h1>
      <p class="text-toned">
        Click the Aforesaid icon at the top of the screen and choose <b>Show Recordings</b>, or run
        <code class="rounded bg-elevated px-1.5 py-0.5 text-sm">aforesaid web</code>.
      </p>
      <p class="text-muted">{{ problem ?? 'Each opened page gets its own key, so that no other website can read your calls.' }}</p>
    </div>
  </main>
</template>
