<script setup lang="ts">
import type { DropdownMenuItem } from '@nuxt/ui'
import { computed, shallowRef } from 'vue'
import type { Person } from '../api/types'
import { personName, sameName } from '../lib/people'
import { day } from '../lib/time'
import { useForgetPerson, useMergePeople, useRenamePerson } from '../queries/people'

const { person, people } = defineProps<{ person: Person; people: Person[]; /** Their voice. */ playing: boolean }>()
const emit = defineEmits<{ play: []; stop: [] }>()
const { mutate: rename } = useRenamePerson()
const { mutate: merge } = useMergePeople()
const { mutate: forget } = useForgetPerson()

const SHOWN = 4
const asking = shallowRef<'rename' | 'merge' | 'forget'>()
const draft = shallowRef('')
const into = shallowRef<string>()
const name = computed(() => personName(person))
const others = computed(() => people.filter((p) => p.id !== person.id).map((p) => ({ label: personName(p), value: p.id })))
const isTaken = computed(() => people.some((p) => p.id !== person.id && sameName(p.name, draft.value)))
const count = computed(() => (person.recordings.length === 1 ? '1 recording' : `${person.recordings.length} recordings`))
const zone = Intl.DateTimeFormat().resolvedOptions().timeZone

function ask(what: 'rename' | 'merge' | 'forget') {
  draft.value = person.name ?? ''
  into.value = undefined
  asking.value = what
}
const items = computed<DropdownMenuItem[][]>(() => [
  [
    { label: person.name ? 'Rename' : 'Give a name', icon: 'i-lucide-pencil', onSelect: () => ask('rename') },
    ...(person.name ? [{ label: 'Remove name', icon: 'i-lucide-eraser', onSelect: () => rename({ id: person.id, name: '' }) }] : []),
    ...(others.value.length ? [{ label: 'Same person as…', icon: 'i-lucide-merge', onSelect: () => ask('merge') }] : [])
  ],
  [{ label: 'Forget…', icon: 'i-lucide-trash-2', color: 'error', onSelect: () => ask('forget') }]
])
const open = computed({ get: () => asking.value !== undefined, set: (now) => { if (!now) asking.value = undefined } })
const title = computed(() => ({ rename: 'Name', merge: `Who is the same person as ${name.value}?`, forget: `Forget ${name.value}?` })[asking.value ?? 'rename'])
const text = computed(() => ({
  rename: 'Changes in all recordings.',
  merge: 'Both become one person in all recordings. This cannot be undone.',
  forget: 'The speaker gets a number again in all recordings, and the voice is forgotten too. Recordings and texts stay, also where the name was said aloud.'
})[asking.value ?? 'rename'])
const ready = computed(() => asking.value === 'forget' || (asking.value === 'merge' ? into.value !== undefined : draft.value.trim() !== '' && !isTaken.value))

function confirm() {
  if (!ready.value) return
  if (asking.value === 'rename') rename({ id: person.id, name: draft.value.trim() })
  if (asking.value === 'merge') merge({ id: person.id, into: into.value! })
  if (asking.value === 'forget') forget(person.id)
  asking.value = undefined
}
</script>

<template>
  <li class="flex items-start gap-3 py-3">
    <UButton
      :icon="playing ? 'i-lucide-square' : 'i-lucide-volume-2'" :aria-label="playing ? 'Stop' : `Hear ${name}`" color="neutral" variant="ghost"
      :disabled="!person.sample" :title="person.sample ? undefined : 'There is no sentence with sound in which this person speaks alone.'" @click="playing ? emit('stop') : emit('play')"
    />
    <div class="min-w-0 flex-1">
      <p class="font-medium break-words" :class="person.name ? 'text-highlighted' : 'text-muted'">{{ name }}</p>
      <p class="flex flex-wrap gap-x-3 text-sm text-muted">
        <span>{{ count }}</span>
        <RouterLink
          v-for="r in person.recordings.slice(0, SHOWN)" :key="r.id" :to="{ name: 'recording', params: { id: r.id } }"
          class="rounded underline decoration-dimmed underline-offset-4 outline-primary hover:text-default focus-visible:outline-2"
        >{{ r.title }}, {{ day(r.startedAt, zone) }}</RouterLink>
        <span v-if="person.recordings.length > SHOWN">and {{ person.recordings.length - SHOWN }} more</span>
      </p>
    </div>
    <UDropdownMenu :items="items">
      <UButton icon="i-lucide-ellipsis" :aria-label="`Change ${name}`" color="neutral" variant="ghost" />
    </UDropdownMenu>
    <UModal v-model:open="open" :title="title" :description="text">
      <template #body>
        <form :id="`person-${person.id}`" @submit.prevent="confirm">
          <UInput v-if="asking === 'rename'" v-model="draft" autofocus maxlength="100" aria-label="Name" autocomplete="off" class="w-full" />
          <p v-if="asking === 'rename' && isTaken" class="mt-2 text-sm text-warning">Someone else has this name. If it is the same person, choose “Same person as…”.</p>
          <USelect v-if="asking === 'merge'" v-model="into" :items="others" aria-label="Person" placeholder="Choose a person" class="w-full" />
        </form>
      </template>
      <template #footer>
        <UButton label="Cancel" color="neutral" variant="outline" @click="asking = undefined" />
        <UButton
          type="submit" :form="`person-${person.id}`" :disabled="!ready" :color="asking === 'forget' ? 'error' : 'primary'"
          :label="{ rename: 'Save', merge: 'Make them one', forget: 'Forget' }[asking ?? 'rename']"
        />
      </template>
    </UModal>
  </li>
</template>
