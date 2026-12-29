<script setup lang="ts">
import { computed } from 'vue'
import type { Translations } from '../api/types'
import { languageName } from '../lib/language'
import { clock, timeOfDay } from '../lib/time'
import { speakerName, suggestedName, type Speakers } from '../lib/people'
import { voiceColor, type Turn } from '../lib/turns'

const { turn, startedAt, timeZone, live, speakers, translations } = defineProps<{
  turn: Turn; current?: number; startedAt: string; timeZone: string; playable: boolean; live?: boolean; speakers: Speakers; translations: Translations
}>()
const emit = defineEmits<{ play: [time: number]; name: [speaker: string] }>()

/** Only the sentences that were translated. The others are in this language already. */
const translated = computed(() => {
  const parts: { to: string; text: string }[] = []
  for (const { to, text } of turn.lines.flatMap((line) => translations[line.id] ?? [])) {
    // The language can change while somebody speaks.
    const last = parts.at(-1)
    if (last?.to === to) last.text += ` ${text}`
    else parts.push({ to, text })
  }
  return parts
})
const color = computed(() => voiceColor(turn.speaker))
/** During a call, who said it is known a moment after the words. */
const name = computed(() => (live && !turn.speaker ? 'Others' : speakerName(turn.speaker, speakers)) + (turn.unsure ? '?' : ''))
const hint = computed(() => (turn.unsure ? 'Several people spoke at once, so this may be someone else.' : undefined))
/** You are always you, and nobody can say who an unknown voice is. */
const canName = computed(() => !turn.mine && turn.speaker !== undefined)
const perhaps = computed(() => suggestedName(turn.speaker, speakers))
const wall = computed(() => timeOfDay(startedAt, timeZone, turn.start))

/** Selecting text to copy it must not start the sound. */
function play(start: number) {
  if (getSelection()?.isCollapsed ?? true) emit('play', start)
}
</script>

<template>
  <article class="mx-auto flex max-w-3xl flex-col px-6 py-2" :class="turn.mine ? 'items-end' : 'items-start'">
    <header class="flex flex-wrap items-baseline gap-x-2 px-1 text-sm" :class="{ 'justify-end': turn.mine }">
      <button
        v-if="canName" type="button" class="rounded font-semibold outline-primary hover:underline focus-visible:outline-2" :style="{ color }"
        :title="hint ?? 'Say who this is'" @click="emit('name', turn.speaker!)"
      >{{ name }}</button>
      <span v-else class="font-semibold" :style="{ color }" :title="hint">{{ name }}</span>
      <button v-if="perhaps" type="button" class="rounded text-primary outline-primary hover:underline focus-visible:outline-2" @click="emit('name', turn.speaker!)">{{ perhaps }}?</button>
      <span v-if="turn.echo" class="text-warning">possibly an echo</span>
      <time class="text-muted tabular-nums">{{ wall }}</time>
      <span class="text-dimmed tabular-nums">+{{ clock(turn.start) }}</span>
    </header>
    <div class="mt-1 max-w-[34rem] rounded-lg px-3 py-2 leading-relaxed text-default" :class="turn.mine ? 'bg-primary/10' : 'bg-elevated'">
      <p>
      <template v-if="!playable">
        <span v-for="line in turn.lines" :key="line.id" :class="{ 'text-muted italic': line.speaking }">{{ line.text }}{{ ' ' }}</span>
      </template>
      <template v-for="line in turn.lines" v-else :key="line.id">
        <span
          role="button" tabindex="0" :aria-current="line.id === current ? 'true' : undefined" class="line" :class="{ current: line.id === current }"
          @click="play(line.start)" @keydown.enter="emit('play', line.start)" @keydown.space.prevent
          @keyup.space="emit('play', line.start)"
        >{{ line.text }}</span>{{ ' ' }}
      </template>
      </p>
      <div v-for="(part, index) in translated" :key="index" role="group" aria-label="Translation" class="mt-2 flex gap-2 border-t border-accented pt-2 text-sm text-toned">
        <span role="img" :aria-label="languageName(part.to)" :title="languageName(part.to)" class="mt-1 flex h-fit shrink-0 text-muted"><UIcon name="i-lucide-languages" class="size-3.5" /></span>
        <p :lang="part.to">{{ part.text }}</p>
      </div>
    </div>
  </article>
</template>

<style scoped>
.line {
  cursor: pointer;
  border-radius: 0.2rem;
  box-decoration-break: clone;
}
.line:hover {
  text-decoration: underline;
  text-decoration-color: var(--ui-text-dimmed);
  text-underline-offset: 0.25em;
}
.line:focus-visible {
  outline: 2px solid var(--ui-primary);
}
.current {
  background: color-mix(in oklab, var(--ui-primary) 28%, transparent);
}
</style>
