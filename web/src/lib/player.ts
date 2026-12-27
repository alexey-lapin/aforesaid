import { useEventListener } from '@vueuse/core'
import { readonly, shallowRef, watch, type Ref } from 'vue'

/** The one player of a recording. The address arrives when the app has prepared the sound, which can take a while. */
export function usePlayer(audio: Readonly<Ref<HTMLAudioElement | null>>, url: Readonly<Ref<string | undefined>>) {
  /** What the listener wants. It stays true while the sound is being fetched after a jump. */
  const playing = shallowRef(false)
  const time = shallowRef(0)
  const duration = shallowRef(0)
  const rate = shallowRef(1)
  const problem = shallowRef<string>()

  watch([audio, url], ([element, address]) => {
    if (!element) return
    if (!address) {
      if (element.src) element.pause()
      return element.removeAttribute('src')
    }
    element.src = address
    element.defaultPlaybackRate = element.playbackRate = rate.value
    // Somebody chose a sentence before the sound was ready.
    if (time.value) element.currentTime = time.value
    if (playing.value) play()
  }, { immediate: true, flush: 'post' })

  useEventListener(audio, 'play', () => { playing.value = true })
  useEventListener(audio, ['pause', 'ended'], () => { playing.value = false })
  useEventListener(audio, 'timeupdate', () => { time.value = audio.value?.currentTime ?? 0 })
  useEventListener(audio, 'loadedmetadata', () => { duration.value = audio.value?.duration ?? 0 })
  useEventListener(audio, 'error', () => {
    if (url.value) problem.value = 'The sound cannot be played.'
  })

  function seek(to: number) {
    time.value = Math.max(0, duration.value ? Math.min(to, duration.value) : to)
    if (audio.value && url.value) audio.value.currentTime = time.value
  }
  function play() {
    playing.value = true
    // The browser may refuse if the click was long ago. The place is kept, so that Play continues from there.
    if (url.value) void audio.value?.play().catch(() => { playing.value = false })
  }
  function toggle() {
    if (!playing.value) return play()
    playing.value = false
    audio.value?.pause()
  }
  function playFrom(from: number) {
    seek(from)
    play()
  }
  function setRate(value: number) {
    rate.value = value
    if (audio.value) audio.value.defaultPlaybackRate = audio.value.playbackRate = value
  }

  return { playing: readonly(playing), time: readonly(time), duration: readonly(duration), rate: readonly(rate), problem: readonly(problem), seek, toggle, playFrom, setRate }
}
