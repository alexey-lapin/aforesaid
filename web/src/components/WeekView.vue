<script setup lang="ts">
import { useIntervalFn, useNow } from '@vueuse/core'
import { computed, shallowRef } from 'vue'
import type { Recording } from '../api/types'
import { dayKey } from '../lib/time'
import { HOUR, sevenDays, week } from '../lib/week'

const { recordings } = defineProps<{ recordings: Recording[] }>()

const now = useNow({ scheduler: (tick) => useIntervalFn(tick, 60_000) })
const weeksAgo = shallowRef(0)
const days = computed(() => sevenDays(weeksAgo.value, now.value))
const shown = computed(() => week(recordings, days.value, now.value))
const hours = computed(() => Array.from({ length: shown.value.last - shown.value.first }, (_, i) => ({ hour: shown.value.first + i, top: i * HOUR })))
const height = computed(() => hours.value.length * HOUR)
const line = computed(() => (now.value.getHours() + now.value.getMinutes() / 60 - shown.value.first) * HOUR)
const keys = computed(() => recordings.map((r) => dayKey(Date.parse(r.startedAt), r.timeZone)))
const isFirst = computed(() => !keys.value.some((key) => key < days.value[0]!.key))
const isLast = computed(() => weeksAgo.value <= 0 && !keys.value.some((key) => key > days.value[6]!.key))
/** The buttons stay usable for the keyboard, which would otherwise lose its place at the end. */
function go(weeks: number, isEnd: boolean) {
  if (!isEnd) weeksAgo.value += weeks
}

const text = (date: Date, options: Intl.DateTimeFormatOptions) => new Intl.DateTimeFormat('en-GB', options).format(date)
const title = computed(() => {
  if (!weeksAgo.value) return 'Last seven days'
  const [from, to] = [days.value[0]!, days.value[6]!].map((d) => text(d.date, { day: 'numeric', month: 'long' }))
  return `${from} to ${to}`
})
</script>

<template>
  <section aria-labelledby="week">
    <div class="flex items-center gap-1">
      <h2 id="week" class="flex-1 font-semibold text-highlighted" aria-live="polite">{{ title }}</h2>
      <UButton icon="i-lucide-chevron-left" aria-label="Seven days earlier" color="neutral" variant="ghost" class="aria-disabled:opacity-40" :aria-disabled="isFirst || undefined" @click="go(1, isFirst)" />
      <UButton icon="i-lucide-chevron-right" aria-label="Seven days later" color="neutral" variant="ghost" class="aria-disabled:opacity-40" :aria-disabled="isLast || undefined" @click="go(-1, isLast)" />
    </div>
    <div class="mt-2 grid grid-cols-[1.75rem_repeat(7,minmax(0,1fr))] sm:grid-cols-[2.25rem_repeat(7,minmax(0,1fr))]">
      <span />
      <p v-for="day in days" :key="day.key" class="pb-2 text-center text-xs sm:text-sm" :class="day.isToday ? 'font-semibold text-highlighted' : 'text-muted'">
        <span class="block sm:inline">{{ text(day.date, { weekday: 'short' }) }}</span> {{ day.date.getDate() }}
      </p>
      <div class="relative" :style="{ height: `${height}px` }" aria-hidden="true">
        <span v-for="h in hours" :key="h.hour" class="absolute right-2 -translate-y-1/2 text-xs text-muted tabular-nums" :style="{ top: `${h.top}px` }">{{ h.hour }}</span>
      </div>
      <div v-for="day in days" :key="day.key" class="relative border-l border-default" :class="{ 'bg-elevated/50': day.isToday }">
        <span v-for="h in hours" :key="h.hour" class="absolute inset-x-0 border-t border-muted" :style="{ top: `${h.top}px` }" />
        <RouterLink
          v-for="block in shown.blocks[day.key]" :key="block.id" :to="{ name: 'recording', params: { id: block.id } }" class="call" :class="block.state"
          :title="`${block.title}, ${block.time}`" :aria-label="`${block.title}, ${text(day.date, { weekday: 'long' })} ${block.time}`"
          :style="{ top: `${block.top}px`, height: `${block.height - 1}px`, left: `calc(${(block.lane / block.lanes) * 100}% + 2px)`, width: `calc(${100 / block.lanes}% - 4px)` }"
        >
          <span class="hidden" :class="block.height >= 36 ? 'sm:line-clamp-2' : 'truncate sm:block'">{{ block.title }}</span>
        </RouterLink>
        <!-- The end of a running call says the same, and its title stays readable. -->
        <span v-if="day.isToday && line >= 0 && line <= height && !shown.blocks[day.key]?.some((b) => b.state === 'recording')" class="pointer-events-none absolute inset-x-0 border-t-2 border-error" :style="{ top: `${line}px` }" />
      </div>
    </div>
  </section>
</template>

<style scoped>
.call {
  --colour: var(--voice-you);
  position: absolute;
  overflow: hidden;
  padding: 1px 6px;
  border-radius: 0.25rem;
  background: color-mix(in oklab, var(--colour) 15%, var(--ui-bg));
  /* Darker on a light page, lighter on a dark one, so that small letters stay readable. */
  color: color-mix(in oklab, var(--colour) 65%, var(--ui-text-highlighted));
  font-size: 0.75rem;
  font-weight: 500;
  line-height: 1rem;
}
.call:hover {
  background: color-mix(in oklab, var(--colour) 22%, var(--ui-bg));
}
.call:focus-visible {
  outline: 2px solid var(--ui-primary);
  outline-offset: 1px;
}
.failed {
  --colour: var(--ui-error);
  box-shadow: inset 0 0 0 1px color-mix(in oklab, var(--colour) 45%, transparent);
}
.recording,
.recording:hover {
  background: color-mix(in oklab, var(--ui-error) 75%, var(--ui-text-highlighted));
  color: var(--ui-bg);
}
</style>
