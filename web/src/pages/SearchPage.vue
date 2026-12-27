<script setup lang="ts">
import { computed, shallowRef, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { byRecording, parts } from '../lib/search'
import { clock, day, timeOfDay } from '../lib/time'
import { usePeople } from '../queries/people'
import { useSearch } from '../queries/search'

const route = useRoute()
const router = useRouter()
const query = (name: string) => computed(() => (typeof route.query[name] === 'string' ? route.query[name] : ''))
const text = query('q')
const person = query('person')
const limit = shallowRef(50)
watch([text, person], () => (limit.value = 50))

const { data: result, error } = useSearch(text, () => person.value || undefined, limit)
const groups = computed(() => byRecording(result.value?.hits ?? []))

const { data: people } = usePeople()
const EVERYONE = 'everyone'
const choices = computed(() => [
  { label: 'Said by anyone', value: EVERYONE }, { label: 'You', value: 'you' },
  ...(people.value ?? []).flatMap((p) => (p.name ? [{ label: p.name, value: p.name }] : []))
])
const choose = (value: string) => router.replace({ query: { ...route.query, person: value === EVERYONE ? undefined : value } })
</script>

<template>
  <UDashboardPanel id="search">
    <template #header>
      <UDashboardNavbar title="Search">
        <template #right>
          <USelect :model-value="person || EVERYONE" :items="choices" aria-label="Said by" class="w-44" @update:model-value="choose" />
        </template>
      </UDashboardNavbar>
    </template>
    <template #body>
      <p v-if="error" class="m-auto text-error">{{ error.message }}</p>
      <div v-else-if="result && text" class="mx-auto w-full max-w-3xl space-y-8" aria-live="polite">
        <p v-if="result.left" class="text-sm text-muted">{{ result.left }} recordings have not been looked through yet.</p>
        <p v-if="!groups.length" class="pt-16 text-center text-muted">Nobody said this in your recordings. Try fewer words, or another word for it.</p>
        <section v-for="group in groups" :key="group.recording" :aria-label="group.first.title">
          <h2 class="flex items-baseline gap-2 px-3 pb-1">
            <RouterLink :to="{ name: 'recording', params: { id: group.recording } }" class="truncate font-semibold text-highlighted hover:underline">{{ group.first.title }}</RouterLink>
            <span class="shrink-0 text-sm text-muted">{{ day(group.first.startedAt, group.first.timeZone) }}, {{ timeOfDay(group.first.startedAt, group.first.timeZone, 0, false) }}</span>
          </h2>
          <ul>
            <li v-for="hit in group.hits" :key="hit.line">
              <RouterLink
                :to="{ name: 'recording', params: { id: hit.recording }, query: { at: hit.start } }"
                class="flex gap-4 rounded-md px-3 py-2 outline-primary hover:bg-elevated/60 focus-visible:outline-2"
              >
                <span class="w-14 shrink-0 text-right text-sm leading-6 text-muted tabular-nums">{{ clock(hit.start) }}</span>
                <span class="min-w-0"><span class="font-medium text-toned">{{ hit.speaker }}:</span>{{ ' ' }}<template v-for="(part, index) in parts(hit.text, hit.marks)" :key="index"><mark v-if="part.found" class="rounded-xs bg-primary/25 text-highlighted">{{ part.text }}</mark><template v-else>{{ part.text }}</template></template></span>
              </RouterLink>
            </li>
          </ul>
        </section>
        <UButton v-if="result.more && limit < 500" label="Show more" color="neutral" variant="outline" class="mx-auto flex" @click="limit = Math.min(limit * 3, 500)" />
      </div>
      <p v-else-if="!text" class="m-auto text-muted">Type what you remember. Other forms of a word are found too.</p>
    </template>
  </UDashboardPanel>
</template>
