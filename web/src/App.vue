<script setup lang="ts">
import { storeToRefs } from 'pinia'
import AccessNeeded from './components/AccessNeeded.vue'
import AppShell from './components/AppShell.vue'
import { useAccessStore } from './stores/access'

const { allowed, problem } = storeToRefs(useAccessStore())
</script>

<template>
  <UApp>
    <AppShell v-if="allowed" />
    <AccessNeeded v-else :problem="problem" />
  </UApp>
</template>
