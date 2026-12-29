<script setup lang="ts">
import CallAppsSetting from '../components/CallAppsSetting.vue'
import KeepSoundSetting from '../components/KeepSoundSetting.vue'
import LanguageSelect from '../components/LanguageSelect.vue'
import PageSection from '../components/PageSection.vue'
import SettingRow from '../components/SettingRow.vue'
import SpeechModels from '../components/SpeechModels.vue'
import SummarySetting from '../components/SummarySetting.vue'
import { useStatus } from '../queries/recordings'
import { usePreferences, useSetPreferences } from '../queries/settings'

const { data: status } = useStatus()
const { data: preferences, error } = usePreferences()
const { mutate: set } = useSetPreferences()
</script>

<template>
  <UDashboardPanel id="settings">
    <template #header><UDashboardNavbar title="Settings" /></template>
    <template #body>
      <div class="mx-auto w-full max-w-2xl space-y-6">
        <CallAppsSetting v-if="status" :apps="status.apps" :automatic="status.automatic && !status.suspendedUntil" />
        <p v-if="error" class="text-error">{{ error.message }}</p>
        <template v-else-if="preferences">
          <PageSection title="Text and translation" description="All of this happens on this computer. Nothing is sent anywhere.">
            <SettingRow title="Live text" description="Shows what is being said during a call. Uses some battery.">
              <USwitch :model-value="preferences.live" aria-label="Live text" @update:model-value="set({ live: $event })" />
            </SettingRow>
            <SettingRow title="Make a transcript" description="After each recording. More accurate than the live text, and with the speakers told apart.">
              <USwitch :model-value="preferences.transcribe" aria-label="Make a transcript" @update:model-value="set({ transcribe: $event })" />
            </SettingRow>
            <SettingRow title="Translate new recordings" description="Below each sentence that is not in this language already. Each recording can have another one.">
              <LanguageSelect :language="preferences.translateTo" label="Translate new recordings" @change="set({ translateTo: $event })" />
            </SettingRow>
          </PageSection>
          <SpeechModels v-if="status" :work="status.work" :speech="preferences.speech" :live="preferences.live" :host="preferences.modelHost" @choose="set({ speech: $event })" />
          <SummarySetting :summary="preferences.summary" />
          <PageSection title="Keeping sound" description="Transcripts always stay. Sound without a complete transcript is never deleted.">
            <KeepSoundSetting
              sound="originals" :keeping="preferences.keeping" title="Keep the original tracks" description="Needed to make a transcript again."
              @change="set({ keeping: $event, keepingBefore: preferences.keeping })"
            />
            <KeepSoundSetting
              sound="merged" :keeping="preferences.keeping" title="Keep the merged sound"
              description="For listening, and over ten times smaller. Never goes before the originals."
              @change="set({ keeping: $event, keepingBefore: preferences.keeping })"
            />
          </PageSection>
          <PageSection title="General">
            <SettingRow title="Appearance" description="Of this page, in this browser."><UColorModeSelect aria-label="Appearance" class="w-36" /></SettingRow>
            <SettingRow title="Show notifications" description="When a recording starts, is saved, or has a problem.">
              <USwitch :model-value="preferences.notifications" aria-label="Show notifications" @update:model-value="set({ notifications: $event })" />
            </SettingRow>
            <SettingRow title="Open at login" description="Calls are only recorded while Aforesaid is open.">
              <USwitch :model-value="preferences.openAtLogin" aria-label="Open at login" @update:model-value="set({ openAtLogin: $event })" />
            </SettingRow>
          </PageSection>
        </template>
      </div>
    </template>
  </UDashboardPanel>
</template>
