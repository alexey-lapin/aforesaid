<script setup lang="ts">
import CallAppsSetting from '../components/CallAppsSetting.vue'
import KeepSoundSetting from '../components/KeepSoundSetting.vue'
import LanguageSelect from '../components/LanguageSelect.vue'
import PageSection from '../components/PageSection.vue'
import SettingRow from '../components/SettingRow.vue'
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
      <div class="mx-auto w-full max-w-2xl space-y-10 py-2">
        <CallAppsSetting v-if="status" :apps="status.apps" :automatic="status.automatic" />
        <p v-if="error" class="text-error">{{ error.message }}</p>
        <template v-else-if="preferences">
          <PageSection title="During a recording">
            <SettingRow title="Live text" description="Shows what is being said. Uses some battery during calls.">
              <USwitch :model-value="preferences.live" aria-label="Live text" @update:model-value="set({ live: $event })" />
            </SettingRow>
          </PageSection>
          <PageSection title="Translation">
            <SettingRow title="Translate new recordings" description="On this Mac, below each sentence. What is said in this language already stays as it is. You can choose another one for each recording.">
              <LanguageSelect :language="preferences.translateTo" label="Translate new recordings" @change="set({ translateTo: $event })" />
            </SettingRow>
          </PageSection>
          <PageSection title="After a recording">
            <SettingRow title="Make a transcript" description="On this Mac. Nothing is sent anywhere.">
              <USwitch :model-value="preferences.transcribe" aria-label="Make a transcript" @update:model-value="set({ transcribe: $event })" />
            </SettingRow>
            <KeepSoundSetting
              sound="originals" :keeping="preferences.keeping" title="Keep the original tracks"
              description="Needed to make a transcript again. Sound without a complete transcript is never deleted."
              @change="set({ keeping: $event, keepingBefore: preferences.keeping })"
            />
            <KeepSoundSetting
              sound="merged" :keeping="preferences.keeping" title="Keep the merged sound"
              description="For listening, and over ten times smaller. Never goes before the originals. Transcripts always stay."
              @change="set({ keeping: $event, keepingBefore: preferences.keeping })"
            />
          </PageSection>
          <PageSection title="Summaries">
            <SummarySetting :summary="preferences.summary" @change="set({ summary: $event })" />
          </PageSection>
          <PageSection title="This Mac">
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
