<script setup lang="ts">
import { computed } from 'vue'
import type { Status } from '../api/types'
import { timeOfDay } from '../lib/time'
import { useAutomatic } from '../queries/recordings'

const { status } = defineProps<{ status: Status }>()
const { mutate: set, isLoading } = useAutomatic()

const on = computed(() => status.automatic && !status.suspendedUntil)
const description = computed(() => {
  const zone = Intl.DateTimeFormat().resolvedOptions().timeZone
  if (status.automatic && status.suspendedUntil) return `On again at ${timeOfDay(status.suspendedUntil, zone, 0, false)}`
  const names = status.apps.filter((app) => app.automatic).map((app) => app.name)
  return names.length ? `For ${names.join(', ')}` : 'Choose apps in Settings first'
})
</script>

<template>
  <USwitch :model-value="on" :loading="isLoading" label="Record calls automatically" :description="description" @update:model-value="set($event)" />
</template>
