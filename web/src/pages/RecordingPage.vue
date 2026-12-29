<script setup lang="ts">
import { useLocalStorage } from '@vueuse/core'
import { computed, shallowRef, useTemplateRef, watch } from 'vue'
import { useRouter } from 'vue-router'
import LanguageSelect from '../components/LanguageSelect.vue'
import NameSpeaker from '../components/NameSpeaker.vue'
import PlayerBar from '../components/PlayerBar.vue'
import RecordingInfo from '../components/RecordingInfo.vue'
import RecordingMenu from '../components/RecordingMenu.vue'
import RecordingSummary from '../components/RecordingSummary.vue'
import RecordingTitle from '../components/RecordingTitle.vue'
import TranscriptChat from '../components/TranscriptChat.vue'
import { usePlayer } from '../lib/player'
import { useText } from '../lib/text'
import { day, timeOfDay } from '../lib/time'
import { turns } from '../lib/turns'
import { useSpeakers } from '../queries/people'
import { useTranslate } from '../queries/translations'
import { useChangeRecording, useDelete, useRecordings, useSound, useStatus, useTranscribe } from '../queries/recordings'

const { id, at } = defineProps<{ id: string; /** The moment to show, in seconds. */ at?: number }>()
const router = useRouter()

const { data: recordings, isPending } = useRecordings()
const { data: status } = useStatus()
const recording = computed(() => recordings.value?.find((r) => r.id === id))
const finished = computed(() => recording.value !== undefined && recording.value.state !== 'recording')

const running = computed(() => recording.value?.state === 'recording')
const { translated, translations, transcript, error: transcriptError, isLoading, isLive, tabs, tab, lines } = useText(() => id, recording, status)
const all = computed(() => turns(lines.value))
const tabItems = computed(() => tabs.value.map((value) => ({ value, label: { transcript: 'Transcript', summary: 'Summary', live: 'Live text', info: 'Info' }[value] })))
const { data: known } = useSpeakers(() => id)
/** The Info tab shows the speakers of the transcript, if there is one. */
const showsLive = computed(() => isLive.value || tab.value === 'live' || !transcript.value)
/** Text and names arrive separately. Number 1 of a new transcript can be somebody else, so names wait for their own text. */
const speakers = computed(() => {
  if (showsLive.value) return known.value?.live ?? {}
  return (known.value?.revision === transcript.value?.revision && known.value?.transcript) || {}
})
/** The speaker the reader wants to name. */
const naming = shallowRef<string>()
const waitingForText = computed(() => {
  switch (status.value?.live) {
    case 'running': return 'Listening. The text appears here while people speak.'
    case 'starting': return 'Getting ready to write along.'
    case 'missing': return 'The speech models are missing, so there is no live text. You can download them in Settings.'
    case 'failed': return 'The live text stopped working. The transcript is still made after the call.'
    default: return 'Live text is off. The transcript is made after the call.'
  }
})

const hasSound = computed(() => finished.value && !recording.value?.audioDeletedAt)
const { data: sound, error: soundError } = useSound(() => id, hasSound)
// Nothing is left to listen to once the recording is deleted, also when that happened elsewhere.
const soundUrl = computed(() => (hasSound.value ? sound.value?.url : undefined))
const player = usePlayer(useTemplateRef<HTMLAudioElement>('audio'), soundUrl)

watch(() => at, (moment) => { if (moment) player.seek(moment) }, { immediate: true })

const { mutate: transcribe } = useTranscribe()
const { mutate: translate } = useTranslate()
/** Only hidden from view. Translating goes on, so that nothing is missing when they are shown again. */
const showsTranslations = useLocalStorage('aforesaid-shows-translations', true)
const hasTranslations = computed(() =>
  (tab.value === 'transcript' || tab.value === 'live') && (!!translated.value?.to || Object.keys(translations.value).length > 0))
const { mutate: change } = useChangeRecording()
const renaming = shallowRef(false)
watch(() => id, () => (renaming.value = false))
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
      <!-- The title is cut by itself. Here that would also cut the glow of its field. -->
      <UDashboardNavbar :ui="{ title: 'overflow-visible min-w-0' }">
        <template #title>
          <RecordingTitle v-if="recording" v-model:editing="renaming" :title="recording.title" @rename="change({ id, change: { title: $event } })" />
          <template v-else>Recording</template>
        </template>
        <template #trailing><span class="hidden truncate text-sm text-muted sm:inline">{{ when }}</span></template>
        <template #right>
          <UTooltip v-if="recording && hasTranslations" :text="showsTranslations ? 'Hide translations' : 'Show translations'">
            <UButton
              :icon="showsTranslations ? 'i-lucide-eye' : 'i-lucide-eye-off'" aria-label="Show translations" :aria-pressed="showsTranslations" color="neutral" variant="ghost"
              @click="showsTranslations = !showsTranslations"
            />
          </UTooltip>
          <LanguageSelect v-if="recording && translated" :language="translated.to" label="Translate into" @change="translate({ id, to: $event, isLive })" />
          <RecordingMenu v-if="recording" :recording="recording" :busy="working || waiting" :can-choose="status?.work.hasParakeet ?? false" @delete="deleteIt" />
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

        <UTabs v-model="tab" :items="tabItems" :content="false" variant="link" color="neutral" class="shrink-0" :ui="{ list: 'px-4' }" />
        <p v-if="translated?.problem" class="shrink-0 border-b border-default px-6 py-2 text-sm text-warning">{{ translated.problem }}</p>
        <NameSpeaker :id="id" v-model:speaker="naming" :speakers="speakers" :revision="showsLive ? undefined : transcript?.revision" />
        <p v-if="tab === 'live' && !isLive" class="shrink-0 border-b border-default px-6 py-2 text-sm text-muted">
          Written during the call. {{ transcript ? 'The transcript is more accurate.' : working || waiting ? 'The transcript will be more accurate.' : '' }}
        </p>
        <p v-if="running && all.length && status?.live === 'failed'" class="shrink-0 border-b border-default px-6 py-2 text-sm text-warning">{{ waitingForText }}</p>

        <RecordingInfo v-if="tab === 'info'" :key="id" :recording="recording" :changes="status?.changes" :lines="lines" :speakers="speakers" @name="naming = $event" />
        <RecordingSummary v-else-if="tab === 'summary'" :id="id" :key="`summary ${id}`" :revision="recording.transcript?.revision" :playable="hasSound" :is-named="!recording.titleFrom" @play="player.playFrom" />
        <TranscriptChat
          v-else-if="all.length" :key="isLive ? 'live' : tab" :live="isLive" :turns="all" :lines="lines" :time="player.time.value" :playing="player.playing.value"
          :started-at="recording.startedAt" :time-zone="recording.timeZone" :playable="hasSound" :speakers="speakers" :translations="translations" :hides-translations="!showsTranslations" @play="player.playFrom" @name="naming = $event"
        />
        <div v-else-if="isLoading" class="mx-auto w-full max-w-3xl space-y-4 p-6"><USkeleton v-for="n in 5" :key="n" class="h-16" /></div>
        <div v-else class="m-auto max-w-sm space-y-3 p-6 text-center text-muted">
          <p v-if="transcriptError">{{ transcriptError.message }}</p>
          <p v-else-if="transcript">No speech was found.</p>
          <p v-else-if="running">{{ waitingForText }}</p>
          <p v-else-if="working || waiting">{{ working ? 'This takes about a minute for an hour of talk.' : 'Waiting for its turn.' }}</p>
          <template v-else>
            <p>{{ recording.transcript?.problem ?? 'This recording has no transcript.' }}</p>
            <UButton label="Make transcript" @click="transcribe({ id })" />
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
