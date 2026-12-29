<script setup lang="ts">
import { computed } from 'vue'
import { useRouter } from 'vue-router'
import type { Recording, Status } from '../api/types'
import { speakerName } from '../lib/people'
import { day, lengthText, timeOfDay } from '../lib/time'
import { turns } from '../lib/turns'
import { useSpeakers } from '../queries/people'
import { useTranscript } from '../queries/recordings'
import VoiceMap from './VoiceMap.vue'

/** `quiet`: something more important is above it. No words of the call are shown here, because others may see the screen. */
const { recording, work } = defineProps<{ recording: Recording; work: Status['work']; quiet: boolean }>()
const router = useRouter()
const { data: transcript } = useTranscript(() => recording.id, () => recording.transcript?.revision)
const { data: speakers } = useSpeakers(() => recording.id)

const when = computed(() => {
  const length = recording.endedAt && `, ${lengthText(recording.startedAt, recording.endedAt)}`
  return `${day(recording.startedAt, recording.timeZone)} at ${timeOfDay(recording.startedAt, recording.timeZone, 0, false)}${length ?? ''}`
})
/** Without what your microphone heard of the others. */
const lines = computed(() => transcript.value?.lines.filter((l) => !l.flags?.includes('echo')) ?? [])
const who = computed(() => {
  const numbers = [...new Set(lines.value.flatMap((l) => l.speaker ?? []))]
  const known = speakers.value?.revision === transcript.value?.revision ? speakers.value?.transcript : undefined
  const isNamed = (s: string) => s === 'you' || (known?.[s]?.name && known[s].source !== 'suggested')
  // One person can have two numbers.
  const names = [...new Set(numbers.filter(isNamed).map((s) => speakerName(s, known)))].sort((a, b) => Number(b === 'You') - Number(a === 'You'))
  const others = numbers.filter((s) => !isNamed(s)).length
  if (others) names.push(`${others} ${others === 1 ? 'voice' : 'voices'} without a name`)
  if (lines.value.some((l) => !l.speaker)) names.push('unknown voices')
  return new Intl.ListFormat('en-GB').format(names)
})
const state = computed(() => {
  const isAgain = recording.transcript?.revision !== undefined
  if (work.recording === recording.id) return `Making ${isAgain ? 'a new' : 'the'} transcript, ${Math.round((work.progress ?? 0) * 100)}%`
  if (work.queued.includes(recording.id)) return `Waiting for ${isAgain ? 'a new' : 'its'} transcript`
  return isAgain ? '' : 'No transcript'
})
const bubbles = computed(() => turns(lines.value))

function open(event: MouseEvent) {
  if (recording.audioDeletedAt) return
  const place = (event.currentTarget as HTMLElement).getBoundingClientRect()
  const at = Math.floor(((event.clientX - place.left) / place.width) * transcript.value!.duration)
  void router.push({ name: 'recording', params: { id: recording.id }, query: at > 0 ? { at } : {} })
}
</script>

<template>
  <section aria-label="Latest recording">
    <div class="flex flex-wrap items-end gap-x-6 gap-y-4">
      <div class="min-w-0 flex-1 basis-60">
        <p class="text-sm text-muted">{{ when }}</p>
        <h2 class="mt-1 font-semibold text-balance break-words text-highlighted" :class="quiet ? 'text-xl' : 'text-3xl'">{{ recording.title }}</h2>
        <p v-if="who" class="mt-1 text-toned">{{ who }}</p>
        <p v-if="state" class="mt-1 text-toned tabular-nums">{{ state }}</p>
      </div>
      <UButton
        :label="recording.transcript?.revision === undefined ? 'Open recording' : 'Open transcript'" size="lg" :variant="quiet ? 'soft' : 'solid'"
        :to="{ name: 'recording', params: { id: recording.id } }"
      />
    </div>
    <!-- A shortcut for the mouse, to a place in the sound. The keyboard has the button, and the player behind it. -->
    <div
      v-if="bubbles.length" class="mt-5" :class="{ 'cursor-pointer hover:brightness-95': !recording.audioDeletedAt }"
      :title="recording.audioDeletedAt ? undefined : 'Open at this place'" @click="open"
    >
      <VoiceMap :turns="bubbles" :duration="transcript!.duration" />
    </div>
  </section>
</template>
