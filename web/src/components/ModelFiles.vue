<script setup lang="ts">
import { computed } from 'vue'
import type { Status, StorageUse } from '../api/types'
import { size } from '../lib/size'
import { useDownloadModels, useImportModels, useRemoveModel, useSetPreferences, useShowFolder } from '../queries/settings'
import { useDraftsStore } from '../stores/drafts'
import EditableText from './EditableText.vue'
import SettingGroup from './SettingGroup.vue'
import SettingRow from './SettingRow.vue'

type Model = StorageUse['models'][number]
const { use, work } = defineProps<{ use: StorageUse; work: Status['work']; host?: string }>()
const { mutate: show } = useShowFolder()
const drafts = useDraftsStore()
/** A download would still use the saved address, not the one on the screen. */
const isEditing = computed(() => drafts.drafts['model-host'] !== undefined)
const { mutateAsync: change } = useSetPreferences()
const { mutate: download } = useDownloadModels()
const { mutate: add, isLoading: isAdding } = useImportModels()
const { mutate: remove, isLoading: isRemoving } = useRemoveModel()

const percent = computed(() => Math.round((work.progress ?? 0) * 100))
const left = computed(() => use.models.filter((m) => !m.isOptional).reduce((sum, m) => sum + m.missingBytes, 0))
/** All that are fetched together share one number. */
const progress = computed(() => {
  if (work.downloading.length) return 'Getting and checking'
  return work.toDownload.length ? 'Waiting for the work before it' : ''
})
const isBusy = (m: Model) => work.downloading.includes(m.id) || work.toDownload.includes(m.id)
function badge(m: Model) {
  if (work.downloading.includes(m.id)) return { label: 'In progress', color: 'primary' as const }
  if (work.toDownload.includes(m.id)) return { label: 'Waiting' }
  if (m.state === 'incomplete') return { label: 'Incomplete', color: 'warning' as const }
  if (m.isOptional) return { label: 'Optional' }
  return m.state === 'missing' ? { label: 'Not downloaded', color: 'warning' as const } : undefined
}
/** The buttons stay in place while it works, so that the keyboard does not lose them. */
function get(isWorking: boolean, id?: string) {
  if (!isWorking) download(id)
}
async function saveHost(modelHost: string): Promise<boolean> {
  try {
    await change({ modelHost })
    return true
  } catch {
    return false // the reason is already on the screen
  }
}
</script>

<template>
  <SettingGroup title="Downloads">
    <template #action>
      <UButton
        :label="left ? `Download the needed models, ${size(left)}` : 'Check and repair'" size="sm" :color="left ? 'primary' : 'neutral'" :variant="left ? 'solid' : 'outline'"
        :aria-disabled="!!progress || isEditing || undefined" class="aria-disabled:opacity-50" @click="get(!!progress || isEditing)"
      />
    </template>
    <p v-if="work.problem" role="alert" class="py-3 text-sm text-error">{{ work.problem }}</p>
    <div :class="progress ? 'space-y-2 py-3 text-sm' : 'sr-only'">
      <p class="flex justify-between gap-4"><span role="status">{{ progress }}</span><span v-if="work.downloading.length" class="tabular-nums">{{ percent }}%</span></p>
      <UProgress v-if="work.downloading.length" :model-value="percent" size="sm" />
    </div>
    <SettingRow
      v-for="m in use.models" :key="m.id" :title="m.name" :badge="badge(m)" stacks
      :description="`${m.purpose}, ${m.state === 'incomplete' ? `${size(m.bytes)} of ` : ''}${size(m.fullBytes)}`"
    >
      <div v-if="m.isOptional" class="flex shrink-0 gap-2">
        <UButton
          v-if="m.state !== 'installed'" label="Download" :aria-label="`Download ${m.name}`" color="neutral" variant="outline"
          :aria-disabled="isBusy(m) || isEditing || undefined" class="aria-disabled:opacity-50" @click="get(isBusy(m) || isEditing, m.id)"
        />
        <UButton
          v-if="m.state !== 'missing' && !isBusy(m)" label="Remove" :aria-label="`Remove ${m.name}`" color="neutral" variant="ghost" :loading="isRemoving"
          @click="remove(m.id)"
        />
      </div>
    </SettingRow>
    <EditableText
      id="model-host" label="Download from" one-line :text="host ?? ''" placeholder="https://huggingface.co" :save="saveHost"
      help="Another https address must have the same files under the same paths as Hugging Face, without a login. Each file is checked."
    >
      <template #action="{ fill, saving }">
        <UButton v-if="host" label="Use Hugging Face" size="sm" color="neutral" variant="ghost" :disabled="saving" @click="fill('')" />
      </template>
      <template #note="{ saving }">{{ saving ? 'Look for the window of Aforesaid that asks about this address.' : 'Save or cancel before you download.' }}</template>
    </EditableText>
    <SettingRow
      title="Without a Download" stacks
      description="Copy the models folder from another computer and choose it here, or any folder with the files. Each file is checked."
    >
      <UButton
        label="Add from a Folder…" color="neutral" variant="outline" :aria-disabled="isAdding || !!progress || undefined" class="aria-disabled:opacity-50"
        @click="isAdding || progress || add()"
      />
    </SettingRow>
    <SettingRow title="Folder" :description="use.modelsFolder" stacks>
      <UButton label="Show in Finder" aria-label="Show the models in Finder" color="neutral" variant="outline" @click="show({ folder: 'models' })" />
    </SettingRow>
  </SettingGroup>
</template>
