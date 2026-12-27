<script setup lang="ts">
import { computed, shallowRef, watch } from 'vue'
import type { SpeakerChange } from '../api/types'
import { sameName, speakerName, suggestedName, type Speakers } from '../lib/people'
import { useNameSpeaker, usePeople, useRenamePerson } from '../queries/people'

/** Who one speaker of one text is. `speaker` opens the dialog. */
const { id, speakers, revision } = defineProps<{ id: string; speakers: Speakers; /** Nothing for the live text. */ revision?: number }>()
const speaker = defineModel<string>('speaker')

const { data: people } = usePeople()
const { mutate: tell } = useNameSpeaker()
const { mutate: rename } = useRenamePerson()

const open = computed({ get: () => speaker.value !== undefined, set: (now) => { if (!now) speaker.value = undefined } })
/** As it was when the dialog opened, so that a click never means something that changed meanwhile. */
const asked = shallowRef<{ speaker: string; revision?: number; person?: string; name?: string; perhaps?: string }>()
const draft = shallowRef('')
watch(speaker, (now) => {
  if (!now) return
  const who = speakers[now]
  const perhaps = suggestedName(now, speakers)
  asked.value = { speaker: now, revision, person: who?.person, name: perhaps ? undefined : who?.name, perhaps }
  draft.value = asked.value.name ?? ''
}, { immediate: true })

const typed = computed(() => draft.value.trim())
const isNew = computed(() => typed.value !== '' && !sameName(asked.value?.name, typed.value))
/** Others with a name that fits what is typed. */
const others = computed(() => (people.value ?? []).filter((p) =>
  p.name && p.id !== asked.value?.person && (!isNew.value || p.name.toLocaleLowerCase().includes(typed.value.toLocaleLowerCase()))).slice(0, 6))
/** Then a rename would make two people with one name. */
const isTaken = computed(() => (people.value ?? []).some((p) => p.id !== asked.value?.person && sameName(p.name, typed.value)))

function say(change: Pick<SpeakerChange, 'name' | 'person' | 'not'>) {
  if (asked.value) tell({ id, change: { revision: asked.value.revision, speaker: asked.value.speaker, ...change } })
  open.value = false
}
function renameEverywhere() {
  if (asked.value?.person) rename({ id: asked.value.person, name: typed.value })
  open.value = false
}
function submit() {
  // Correcting a spelling and naming somebody else look the same here, so a named speaker needs a button.
  if (isNew.value && !asked.value?.name) say({ name: typed.value })
}
</script>

<template>
  <UModal v-model:open="open" :title="asked?.name ?? `Who is ${speakerName(asked?.speaker)}?`" description="Names stay on this computer.">
    <template #body>
      <div v-if="asked?.perhaps" class="mb-5 flex flex-wrap items-center gap-2">
        <p class="flex-1 text-default">Is this {{ asked.perhaps }}?</p>
        <UButton :label="`Yes, ${asked.perhaps}`" @click="say({ person: asked.person })" />
        <UButton label="No" color="neutral" variant="outline" @click="say({ not: asked.person })" />
      </div>
      <form class="space-y-4" @submit.prevent="submit">
        <UFormField label="Name">
          <UInput v-model="draft" autofocus maxlength="100" autocomplete="off" class="w-full" />
        </UFormField>
        <div v-if="others.length" class="flex flex-wrap items-center gap-2">
          <span class="text-sm text-muted">People you named before:</span>
          <UButton v-for="p in others" :key="p.id" :label="p.name" size="sm" color="neutral" variant="soft" @click="say({ person: p.id })" />
        </div>
        <div class="flex flex-wrap justify-end gap-2">
          <template v-if="asked?.name">
            <UButton :label="`Not ${asked.name}`" color="neutral" variant="ghost" class="mr-auto" @click="say({ not: asked.person })" />
            <UButton label="Someone else" color="neutral" variant="outline" :disabled="!isNew" @click="say({ name: typed })" />
            <UButton label="Rename everywhere" :disabled="!typed || typed === asked.name || isTaken" @click="renameEverywhere" />
          </template>
          <UButton v-else type="submit" label="Save" :disabled="!typed" />
        </div>
        <p v-if="asked?.name" class="text-sm text-muted">
          “Rename everywhere” corrects the name in all recordings. “Someone else” changes only this speaker, here.
        </p>
      </form>
    </template>
  </UModal>
</template>
