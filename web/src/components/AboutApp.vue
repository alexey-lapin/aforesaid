<script setup lang="ts">
const version = __VERSION__
</script>

<template>
  <UModal title="About Aforesaid" description="Records calls and writes them down.">
    <button type="button" class="rounded text-sm text-dimmed outline-primary hover:text-default focus-visible:outline-2">Aforesaid {{ version }}</button>
    <template #body>
      <div class="flex items-start gap-4">
        <img src="/icon.svg" alt="" class="size-14 shrink-0">
        <div class="space-y-3 text-sm text-toned">
          <p class="font-medium text-highlighted">Version {{ version }}</p>
          <p>Recordings, transcripts, translations and names stay on this computer.</p>
          <p>Summaries are the exception: the command you set gets the text of a transcript and may send it elsewhere.</p>
          <p><a href="/licenses.md" target="_blank" class="underline">Licences of the libraries inside</a></p>
        </div>
      </div>
    </template>
  </UModal>
</template>
