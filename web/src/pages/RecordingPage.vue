<script setup lang="ts">
import { computed, shallowRef, useTemplateRef, watch } from 'vue'
import { useRouter } from 'vue-router'
import PlayerBar from '../components/PlayerBar.vue'
import RecordingMenu from '../components/RecordingMenu.vue'
import TranscriptChat from '../components/TranscriptChat.vue'
import { liveLines, useLive } from '../lib/live'
import { usePlayer } from '../lib/player'
import { day, timeOfDay } from '../lib/time'
import { turns } from '../lib/turns'
import { useDelete, useRecordings, useSavedLive, useSound, useStatus, useTranscribe, useTranscript } from '../queries/recordings'

const { id } = defineProps<{ id: string }>()
const router = useRouter()

const { data: recordings, isPending } = useRecordings()
const { data: status } = useStatus()
const recording = computed(() => recordings.value?.find((r) => r.id === id))
const finished = computed(() => recording.value !== undefined && recording.value.state !== 'recording')

const { data: transcript, error: transcriptError, isLoading } = useTranscript(() => id, () => recording.value?.transcript?.revision)

// During the call the text comes by itself. Afterwards it stays beside the transcript, which is better.
const running = computed(() => recording.value?.state === 'recording')
/** Goes on for a moment after the recording, until the last words are there. */
const follows = computed(() => status.value?.liveRecording === id)
const { lines: spoken } = useLive(() => id, follows)
const isLive = computed(() => running.value || follows.value)
const { data: saved } = useSavedLive(() => id, () => finished.value && !follows.value)
const savedLines = computed(() => liveLines(saved.value?.segments ?? []))
const wantsLive = shallowRef(false)
watch(() => id, () => (wantsLive.value = false))
const hasBoth = computed(() => transcript.value !== undefined && savedLines.value.length > 0)
const showsLive = computed(() => !isLive.value && savedLines.value.length > 0 && (wantsLive.value || (!transcript.value && !isLoading.value)))
const lines = computed(() => (isLive.value ? spoken.value : showsLive.value ? savedLines.value : (transcript.value?.lines ?? [])))
const all = computed(() => turns(lines.value))
const waitingForText = computed(() => {
  switch (status.value?.live) {
    case 'running': return 'Listening. The text appears here while people speak.'
    case 'starting': return 'Getting ready to write along.'
    case 'missing': return 'The speech models are missing, so there is no live text. You can download them on the Status page.'
    case 'failed': return 'The live text stopped working. The transcript is still made after the call.'
    default: return 'Live text is off. The transcript is made after the call.'
  }
})

const hasSound = computed(() => finished.value && !recording.value?.audioDeletedAt)
const { data: sound, error: soundError } = useSound(() => id, hasSound)
// Nothing is left to listen to once the recording is deleted, also when that happened elsewhere.
const soundUrl = computed(() => (hasSound.value ? sound.value?.url : undefined))
const player = usePlayer(useTemplateRef<HTMLAudioElement>('audio'), soundUrl)

const { mutate: transcribe } = useTranscribe()
const { mutateAsync: remove } = useDelete()
async function deleteIt() {
  try {
    await remove(id)
  } catch {
    return // the reason is already on the screen
  }
  // Unless the reader went on to another recording meanwhile.
  if (router.currentRoute.value.params.id === id) await router.push('/recordings')
}
const when = computed(() => {
  const r = recording.value
  return r && `${day(r.startedAt, r.timeZone)}, ${timeOfDay(r.startedAt, r.timeZone, 0, false)}`
})
const working = computed(() => status.value?.work.recording === id)
const waiting = computed(() => status.value?.work.queued.includes(id) ?? false)
const warnings = computed(() =>
  [...(recording.value?.warnings ?? []), ...(transcript.value?.warnings ?? []), ...(sound.value?.problems ?? [])].filter((w, i, all) => all.indexOf(w) === i))
</script>

<template>
  <UDashboardPanel id="recording" :ui="{ body: 'p-0 sm:p-0 gap-0 overflow-hidden' }">
    <template #header>
      <UDashboardNavbar :title="recording?.title ?? 'Recording'">
        <template #trailing><span class="truncate text-sm text-muted">{{ when }}</span></template>
        <template #right>
          <RecordingMenu v-if="recording && finished" :recording="recording" :busy="working || waiting" @delete="deleteIt" />
        </template>
      </UDashboardNavbar>
    </template>

    <template #body>
      <p v-if="!recording && !isPending" class="m-auto text-muted">This recording does not exist any more.</p>
      <template v-else-if="recording">
        <UAlert v-if="warnings.length" color="warning" variant="soft" class="shrink-0 rounded-none" :description="warnings.join(' ')" />
        <div v-if="working" class="flex shrink-0 items-center gap-3 border-b border-default px-6 py-3 text-sm text-toned">
          Making the transcript <UProgress :model-value="(status?.work.progress ?? 0) * 100" size="sm" class="flex-1" />
        </div>

        <div v-if="!isLive && (hasBoth || showsLive)" class="flex shrink-0 items-center gap-3 border-b border-default px-6 py-2 text-sm text-muted">
          <template v-if="hasBoth">
            <UButton label="Transcript" size="sm" color="neutral" :variant="showsLive ? 'ghost' : 'soft'" :aria-pressed="!showsLive" @click="wantsLive = false" />
            <UButton label="Live text" size="sm" color="neutral" :variant="showsLive ? 'soft' : 'ghost'" :aria-pressed="showsLive" @click="wantsLive = true" />
          </template>
          <span v-if="showsLive">Written during the call. {{ hasBoth ? 'The transcript is more accurate.' : 'The transcript will be more accurate.' }}</span>
        </div>
        <p v-if="running && all.length && status?.live === 'failed'" class="shrink-0 border-b border-default px-6 py-2 text-sm text-warning">{{ waitingForText }}</p>

        <TranscriptChat
          v-if="all.length" :key="isLive ? 'live' : 'saved'" :live="isLive" :turns="all" :lines="lines" :time="player.time.value" :playing="player.playing.value"
          :started-at="recording.startedAt" :time-zone="recording.timeZone" :playable="hasSound" @play="player.playFrom"
        />
        <div v-else-if="isLoading" class="mx-auto w-full max-w-3xl space-y-4 p-6"><USkeleton v-for="n in 5" :key="n" class="h-16" /></div>
        <div v-else class="m-auto max-w-sm space-y-3 p-6 text-center text-muted">
          <p v-if="transcriptError">{{ transcriptError.message }}</p>
          <p v-else-if="transcript">No speech was found.</p>
          <p v-else-if="running">{{ waitingForText }}</p>
          <p v-else-if="working || waiting">{{ working ? 'This takes about a minute for an hour of talk.' : 'Waiting for its turn.' }}</p>
          <template v-else>
            <p>{{ recording.transcript?.problem ?? 'This recording has no transcript.' }}</p>
            <UButton label="Make transcript" @click="transcribe(id)" />
          </template>
        </div>
      </template>
    </template>

    <template #footer>
      <audio ref="audio" preload="metadata" />
      <PlayerBar
        v-if="hasSound" :turns="all" :time="player.time.value" :duration="player.duration.value || transcript?.duration || 0"
        :playing="player.playing.value" :rate="player.rate.value" :ready="sound !== undefined" :problem="soundError?.message ?? player.problem.value"
        @toggle="player.toggle" @seek="player.seek" @rate="player.setRate"
      />
      <p v-else-if="recording?.audioDeletedAt" class="border-t border-default px-6 py-3 text-sm text-muted">
        The sound was deleted on {{ day(recording.audioDeletedAt, recording.timeZone) }}. The transcript stays.
      </p>
    </template>
  </UDashboardPanel>
</template>
