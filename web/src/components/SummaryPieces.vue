<script setup lang="ts">
import type { Piece } from '../lib/markdown'

defineProps<{ pieces: Piece[]; playable: boolean }>()
const emit = defineEmits<{ play: [time: number] }>()
</script>

<template>
  <template v-for="(piece, index) in pieces" :key="index">
    <button
      v-if="piece.time !== undefined && playable" type="button" :aria-label="`Play from ${piece.text}`"
      class="mx-0.5 rounded text-sm text-primary tabular-nums outline-primary hover:underline focus-visible:outline-2" @click="emit('play', piece.time)"
    >{{ piece.text }}</button>
    <span v-else-if="piece.time !== undefined" class="mx-0.5 text-sm text-muted tabular-nums">{{ piece.text }}</span>
    <strong v-else-if="piece.bold" class="font-semibold text-highlighted">{{ piece.text }}</strong>
    <template v-else>{{ piece.text }}</template>
  </template>
</template>
