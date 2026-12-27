<script setup lang="ts">
import { computed, useTemplateRef } from 'vue'
import { useRouter } from 'vue-router'
import PlayerBar from '../components/PlayerBar.vue'
import RecordingMenu from '../components/RecordingMenu.vue'
import TranscriptChat from '../components/TranscriptChat.vue'
import { usePlayer } from '../lib/player'
import { day, timeOfDay } from '../lib/time'
import { turns } from '../lib/turns'
import { useDelete, useRecordings, useSound, useStatus, useTranscribe, useTranscript } from '../queries/recordings'

const { id } = defineProps<{ id: string }>()
const router = useRouter()

const { data: recordings, isPending } = useRecordings()
const { data: status } = useStatus()
const recording = computed(() => recordings.value?.find((r) => r.id === id))
const finished = computed(() => recording.value !== undefined && recording.value.state !== 'recording')

const { data: transcript, error: transcriptError, isLoading } = useTranscript(() => id, () => recording.value?.transcript?.revision)
const all = computed(() => turns(transcript.value?.lines ?? []))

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

        <TranscriptChat
          v-if="all.length" :turns="all" :lines="transcript!.lines" :time="player.time.value" :playing="player.playing.value"
          :started-at="recording.startedAt" :time-zone="recording.timeZone" :playable="hasSound" @play="player.playFrom"
        />
        <div v-else-if="isLoading" class="mx-auto w-full max-w-3xl space-y-4 p-6"><USkeleton v-for="n in 5" :key="n" class="h-16" /></div>
        <div v-else class="m-auto max-w-sm space-y-3 p-6 text-center text-muted">
          <p v-if="transcriptError">{{ transcriptError.message }}</p>
          <p v-else-if="transcript">No speech was found.</p>
          <p v-else-if="!finished">The transcript is made after the call.</p>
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
