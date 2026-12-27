import { useEventListener } from '@vueuse/core'
import { readonly, shallowRef } from 'vue'

/** Plays a few seconds of one recording at a time. `find` gives the address of its sound, which can take a while. */
export function useSample(find: (recording: string) => Promise<string>) {
  const audio = new Audio()
  const playing = shallowRef<string>()
  const problem = shallowRef<string>()
  let end = 0

  function stop() {
    playing.value = undefined
    audio.pause()
  }
  useEventListener(audio, 'timeupdate', () => { if (audio.currentTime >= end) stop() })
  useEventListener(audio, 'ended', stop)

  async function play(key: string, sample: { recording: string; start: number; end: number }) {
    stop()
    problem.value = undefined
    playing.value = key
    try {
      const url = await find(sample.recording)
      if (playing.value !== key) return // another one was chosen meanwhile
      end = sample.end
      audio.src = url
      audio.currentTime = sample.start
      await audio.play()
    } catch {
      if (playing.value !== key) return // stopped before it began
      playing.value = undefined
      problem.value = 'The sound cannot be played.'
    }
  }
  return { playing: readonly(playing), problem: readonly(problem), play, stop }
}
