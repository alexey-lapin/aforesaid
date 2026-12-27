<script setup lang="ts">
import { refDebounced } from '@vueuse/core'
import { storeToRefs } from 'pinia'
import { shallowRef, useTemplateRef, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useSearchStore } from '../stores/search'

const route = useRoute()
const router = useRouter()
const search = useSearchStore()
const { text: asked } = storeToRefs(search)
const text = shallowRef('')
const settled = refDebounced(text, 250)

watch(settled, (value) => {
  const wanted = value.trim()
  if (wanted === asked.value) return
  if (route.name !== 'search') void router.push({ name: 'search', state: { text: wanted } })
  else if (wanted) search.change({ text: wanted })
  else void router.push('/recordings')
})
// Also after going back, or on to a recording.
watch(asked, (now) => {
  if (now !== text.value.trim()) text.value = now
}, { immediate: true })

// Whoever goes elsewhere while typing does not want to be brought back.
watch(() => route.path, () => { if (route.name !== 'search') text.value = '' })

const input = useTemplateRef('input')
defineShortcuts({ meta_k: () => input.value?.inputRef?.focus() })
</script>

<template>
  <UInput ref="input" v-model="text" type="search" icon="i-lucide-search" placeholder="Search what was said" aria-label="Search what was said" class="w-full">
    <template v-if="!text" #trailing><UKbd value="meta" size="sm" /><UKbd value="K" size="sm" /></template>
  </UInput>
</template>
