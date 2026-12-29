<script setup lang="ts">
import { computed, shallowRef } from 'vue'
import type { Status } from '../api/types'
import { usePrograms, useRemoveApp, useSetApp } from '../queries/settings'
import PageSection from './PageSection.vue'
import SettingRow from './SettingRow.vue'

const { apps, automatic } = defineProps<{ apps: Status['apps']; automatic: boolean }>()
const { data: programs, isPending, error, refetch } = usePrograms()
const { mutate: setApp, mutateAsync: addApp } = useSetApp()
const { mutate: remove } = useRemoveApp()

const known = computed(() => new Set(apps.map((app) => app.id)))
const choices = computed(() => (programs.value ?? []).filter((p) => !known.value.has(p.id)).map((p) => ({ label: p.name, value: p.id })))
const chosen = shallowRef<{ label: string; value: string }>()

async function add() {
  if (!chosen.value) return
  try {
    await addApp({ id: chosen.value.value, name: chosen.value.label, automatic: true })
    chosen.value = undefined
  } catch {
    // The reason is already on the screen, and the choice stays for another try.
  }
}
</script>

<template>
  <PageSection
    title="Call apps"
    :description="automatic ? 'Calls in the apps you choose are recorded without asking, also one that is going on now.' : 'The apps you choose are recorded when you press Record, and by themselves if automatic recording is on.'"
  >
    <SettingRow v-for="app in apps" :key="app.id" :title="app.name" :badge="app.inCall ? { label: 'In a call', color: 'primary' } : undefined">
      <UButton v-if="app.custom" icon="i-lucide-trash-2" :aria-label="`Remove ${app.name}`" color="neutral" variant="ghost" @click="remove(app.id)" />
      <USwitch :model-value="app.automatic" :aria-label="`Record ${app.name} calls`" @update:model-value="setApp({ id: app.id, automatic: $event })" />
    </SettingRow>
    <div class="space-y-2 py-3">
      <UFormField label="Add an app" help="With most apps, a call is noticed when the app uses the microphone and plays sound at the same time. A browser is recorded with the sound of all its tabs, and a video after the call keeps the recording going.">
        <p v-if="error" class="text-error">{{ error.message }} <UButton label="Try again" variant="link" @click="refetch()" /></p>
        <div v-else class="flex gap-2">
          <USelectMenu v-model="chosen" :items="choices" :loading="isPending" placeholder="Choose an app" aria-label="Add an app" class="min-w-0 flex-1" />
          <UButton label="Add" color="neutral" variant="outline" :disabled="!chosen" @click="add" />
        </div>
      </UFormField>
    </div>
  </PageSection>
</template>
