<script setup lang="ts">
import { refDebounced } from '@vueuse/core'
import { computed, shallowRef, useTemplateRef, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'

/** The address holds what is looked for, so that going back from a recording leads to the same results. */
const route = useRoute()
const router = useRouter()
const asked = computed(() => (route.name === 'search' && typeof route.query.q === 'string' ? route.query.q : ''))
const text = shallowRef('')
const settled = refDebounced(text, 250)

watch(settled, (value) => {
  const q = value.trim()
  if (q === asked.value) return
  if (q) void (route.name === 'search' ? router.replace : router.push)({ name: 'search', query: { ...(route.name === 'search' ? route.query : {}), q } })
  else if (route.name === 'search') void router.push('/recordings')
})
// Also after going back, or on to a recording.
watch(asked, (now) => {
  if (now !== text.value.trim()) text.value = now
}, { immediate: true })

const input = useTemplateRef('input')
defineShortcuts({ meta_k: () => input.value?.inputRef?.focus() })
</script>

<template>
  <UInput ref="input" v-model="text" type="search" icon="i-lucide-search" placeholder="Search what was said" aria-label="Search what was said" class="w-full">
    <template v-if="!text" #trailing><UKbd value="meta" size="sm" /><UKbd value="K" size="sm" /></template>
  </UInput>
</template>
