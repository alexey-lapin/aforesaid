import { useDocumentVisibility } from '@vueuse/core'
import { computed, onScopeDispose, shallowRef, toValue, watch, type MaybeRefOrGetter } from 'vue'
import type { Line, LiveSegment, LiveText, Translations } from '../api/types'
import { useAccessStore } from '../stores/access'

/** Puts a segment in the place of its earlier version. The order is that of time. */
export function place(segments: LiveSegment[], segment: LiveSegment): LiveSegment[] {
  const others = segments.filter((s) => s.id !== segment.id)
  if (!segment.lines.length) return others
  const start = segment.lines[0]!.start
  const at = others.findLastIndex((s) => s.lines[0]!.start <= start) + 1
  return others.toSpliced(at, 0, segment)
}

/** Without those of sentences that say something else now. */
export function stillTrue(translations: Translations, before: LiveSegment | undefined, after: LiveSegment): Translations {
  const changed = (before?.lines ?? []).filter((line) => after.lines.find((l) => l.id === line.id)?.text !== line.text)
  if (!changed.some((line) => line.id in translations)) return translations
  const left = { ...translations }
  for (const line of changed) delete left[line.id]
  return left
}

export function liveLines(segments: LiveSegment[]): Line[] {
  return segments
    .flatMap((s) => (s.state === 'speaking' ? s.lines.map((line) => ({ ...line, speaking: true })) : s.lines))
    .sort((a, b) => a.start - b.start)
}

const AGAIN = 1000

/** The text of a recording that is still running. Follows only while the page can be seen, and comes back by itself. */
export function useLive(id: MaybeRefOrGetter<string>, active: MaybeRefOrGetter<boolean>) {
  const access = useAccessStore()
  const visible = useDocumentVisibility()
  const segments = shallowRef<LiveSegment[]>([])
  const translations = shallowRef<Translations>({})
  let stop = new AbortController()
  let timer: ReturnType<typeof setTimeout> | undefined

  async function follow(recording: string, signal: AbortSignal) {
    try {
      for await (const event of access.follow(`recordings/${encodeURIComponent(recording)}/live/events`, signal)) {
        if (signal.aborted) return
        if (event.name === 'all') {
          segments.value = (JSON.parse(event.data) as LiveText).segments
          translations.value = {} // they come right after it
        }
        else if (event.name === 'translated') translations.value = { ...translations.value, ...(JSON.parse(event.data) as Translations) }
        else if (event.name === 'segment') {
          const segment = JSON.parse(event.data) as LiveSegment
          translations.value = stillTrue(translations.value, segments.value.find((s) => s.id === segment.id), segment)
          segments.value = place(segments.value, segment)
        }
      }
    } catch {
      // Not there yet, or the connection was lost. Either way it is tried again, and then everything comes again.
    }
    // Also after the end: live text can be switched off and on again. Once it is really over, `active` says so.
    if (!signal.aborted) timer = setTimeout(() => void follow(recording, signal), AGAIN)
  }
  function end() {
    stop.abort()
    clearTimeout(timer)
  }

  watch(() => toValue(id), () => {
    segments.value = []
    translations.value = {}
  })
  watch([() => toValue(id), () => toValue(active) && visible.value === 'visible'], ([recording, wanted]) => {
    end()
    if (!wanted) return
    stop = new AbortController()
    void follow(recording, stop.signal)
  }, { immediate: true })
  onScopeDispose(end)

  return { lines: computed(() => liveLines(segments.value)), translations }
}
