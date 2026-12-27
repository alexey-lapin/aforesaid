<script setup lang="ts">
import { onBeforeUnmount, watch } from 'vue'
import PeopleTransfer from '../components/PeopleTransfer.vue'
import PersonRow from '../components/PersonRow.vue'
import { useSample } from '../lib/sample'
import { usePeople } from '../queries/people'
import { useFindSound } from '../queries/recordings'

const { data: people, error, isPending } = usePeople()
const { playing, problem, play, stop } = useSample(useFindSound())
onBeforeUnmount(stop)
// Forgotten, or the recording is gone.
watch(people, (all) => { if (playing.value && !all?.find((p) => p.id === playing.value)?.sample) stop() })
</script>

<template>
  <UDashboardPanel id="people">
    <template #header>
      <UDashboardNavbar title="People"><template #right><PeopleTransfer :can-export="people?.some((p) => p.name) ?? false" /></template></UDashboardNavbar>
    </template>
    <template #body>
      <div class="mx-auto w-full max-w-2xl py-2">
        <p v-if="error" class="text-error">{{ error.message }}</p>
        <div v-else-if="isPending" class="space-y-3"><USkeleton v-for="n in 3" :key="n" class="h-12" /></div>
        <p v-else-if="!people?.length" class="max-w-prose text-muted">
          Nobody has a name yet. Open a recording and click on “Speaker 1” to say who that is. It works during a call too.
        </p>
        <template v-else>
          <p v-if="problem" role="alert" class="pb-2 text-sm text-error">{{ problem }}</p>
          <ul aria-label="People" class="divide-y divide-default">
            <PersonRow
              v-for="person in people" :key="person.id" :person="person" :people="people" :playing="playing === person.id"
              @play="person.sample && play(person.id, person.sample)" @stop="stop"
            />
          </ul>
        </template>
      </div>
    </template>
  </UDashboardPanel>
</template>
