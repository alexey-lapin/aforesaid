<script setup lang="ts">
import { useCheck } from '../queries/settings'
import PageSection from './PageSection.vue'

const { data: checks, error, isLoading, mutate: check } = useCheck()
</script>

<template>
  <PageSection title="Does recording work?" description="Tries the microphone, the sound of other apps, the disk and call detection. macOS may ask for a permission.">
    <template #action>
      <UButton :label="checks ? 'Check again' : 'Check now'" color="neutral" variant="outline" :loading="isLoading" @click="check()" />
    </template>
    <p class="sr-only" role="status">{{ isLoading ? 'Checking' : checks ? 'The check is done' : '' }}</p>
    <p v-if="!checks && !error" class="py-3 text-sm text-muted">Not checked since this page was opened.</p>
    <p v-if="error" role="alert" class="py-3 text-sm text-error">{{ error.message }}</p>
    <ul v-if="checks" class="divide-y divide-default text-sm">
      <li v-for="item in checks" :key="item.name" class="flex gap-3 py-3">
        <UIcon :name="item.ok ? 'i-lucide-check' : 'i-lucide-triangle-alert'" class="mt-0.5 size-5 shrink-0" :class="item.ok ? 'text-success' : 'text-error'" />
        <p>
          <span class="font-medium text-highlighted">{{ item.name }}</span><span class="sr-only">{{ item.ok ? ' works' : ' has a problem' }}</span>
          <span class="block text-muted">{{ item.detail }}</span>
        </p>
      </li>
    </ul>
  </PageSection>
</template>
