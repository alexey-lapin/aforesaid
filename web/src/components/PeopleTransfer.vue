<script setup lang="ts">
import type { DropdownMenuItem } from '@nuxt/ui'
import { useFileDialog } from '@vueuse/core'
import { computed } from 'vue'
import type { PeopleFile } from '../api/types'
import { useExportPeople, useImportPeople } from '../queries/people'

const { canExport } = defineProps<{ canExport: boolean }>()
const toast = useToast()
const { mutateAsync: collect } = useExportPeople()
const { mutate: add } = useImportPeople()
const fail = (title: string) => toast.add({ title, color: 'error', icon: 'i-lucide-circle-alert' })

async function save() {
  try {
    const url = URL.createObjectURL(new Blob([JSON.stringify(await collect())], { type: 'application/json' }))
    Object.assign(document.createElement('a'), { href: url, download: 'aforesaid-people.json' }).click()
    URL.revokeObjectURL(url)
  } catch (error) {
    fail((error as Error).message)
  }
}

const { open, onChange } = useFileDialog({ accept: 'application/json,.json', multiple: false, reset: true })
onChange(async (files) => {
  const file = files?.[0]
  if (!file) return
  if (file.size > 16 * 1024 * 1024) return fail('This file is too large.')
  try {
    add(JSON.parse(await file.text()) as PeopleFile) // the app checks it
  } catch {
    fail('This is not a file with people from Aforesaid.')
  }
})

const items = computed<DropdownMenuItem[]>(() => [
  { label: 'Save names and voices', icon: 'i-lucide-download', disabled: !canExport, onSelect: save },
  { label: 'Add from a file…', icon: 'i-lucide-upload', onSelect: () => open() }
])
</script>

<template>
  <UDropdownMenu :items="items" :content="{ align: 'end' }">
    <UButton label="Export or import" icon="i-lucide-arrow-left-right" trailing-icon="i-lucide-chevron-down" color="neutral" variant="outline" />
  </UDropdownMenu>
</template>
