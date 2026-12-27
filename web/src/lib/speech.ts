import type { SpeechChoice } from '../api/types'

/** Who can write down the others after a call. The app decides what "Automatic" means, see SpeechChoice in Sources/AforesaidCore. */
export const SPEECH: { value: SpeechChoice; label: string }[] = [
  { value: 'automatic', label: 'Automatic' },
  { value: 'gigaam', label: 'GigaAM v4' },
  { value: 'parakeet', label: 'Parakeet Ultra' }
]
