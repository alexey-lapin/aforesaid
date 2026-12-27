<script setup lang="ts">
import PersonRow from '../components/PersonRow.vue'
import { usePeople } from '../queries/people'

const { data: people, error, isPending } = usePeople()
</script>

<template>
  <UDashboardPanel id="people">
    <template #header><UDashboardNavbar title="People" /></template>
    <template #body>
      <div class="mx-auto w-full max-w-2xl py-2">
        <p v-if="error" class="text-error">{{ error.message }}</p>
        <div v-else-if="isPending" class="space-y-3"><USkeleton v-for="n in 3" :key="n" class="h-12" /></div>
        <p v-else-if="!people?.length" class="max-w-prose text-muted">
          Nobody has a name yet. Open a recording and click on “Speaker 1” to say who that is. It works during a call too.
        </p>
        <ul v-else aria-label="People" class="divide-y divide-default">
          <PersonRow v-for="person in people" :key="person.id" :person="person" :people="people" />
        </ul>
      </div>
    </template>
  </UDashboardPanel>
</template>
