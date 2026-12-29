import { readFileSync } from 'node:fs'
import { extname, join } from 'node:path'
import { test as base, type Page } from '@playwright/test'
import type { Line, LiveSegment, Person, Preferences, Recording, RecordingSpeakers, RecordingTranslations, SearchHit, SpeakerChange, Status, Summary, Transcript } from '../../src/api/types'

export const origin = 'http://127.0.0.1:4999'
const dist = join(import.meta.dirname, '../../dist')
/** The page must work under the rules of the real server. */
const swift = readFileSync(join(import.meta.dirname, '../../../Sources/AforesaidAgent/Answer.swift'), 'utf8')
const policy = swift.slice(swift.indexOf('"Content-Security-Policy: ')).split('\n').slice(0, 2)
  .map((l) => l.match(/"(.*)"/)![1]).join('').replace('Content-Security-Policy: ', '')
const types: Record<string, string> = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.svg': 'image/svg+xml' }

const sentences = [
  'Good morning, can everybody hear me?', 'Yes, loud and clear.', 'Давайте начнём с плана на неделю.',
  'The release is ready, but the migration still needs a second look before we ship it to everyone.', 'Согласен, я проверю сегодня вечером.',
  'What about the numbers from last week?', 'They went up a little.'
]

/** An hour of talk with four people. */
function talk(): Line[] {
  const speakers = ['you', 's1', 's1', 's2', 'you', 's3', 's2']
  return Array.from({ length: 900 }, (_, i) => {
    const speaker = speakers[i % speakers.length]!
    return { id: i + 1, speaker, track: speaker === 'you' ? 'mic' : 'remote', start: i * 4, end: i * 4 + 3.5, text: sentences[i % sentences.length]! }
  })
}

/** Silence as long as the call, in the simplest format there is. */
function silence(seconds: number): Buffer {
  const rate = 3000
  const b = Buffer.alloc(44 + rate * seconds, 128)
  b.write('RIFF', 0); b.writeUInt32LE(b.length - 8, 4); b.write('WAVEfmt ', 8); b.writeUInt32LE(16, 16); b.writeUInt16LE(1, 20)
  b.writeUInt16LE(1, 22); b.writeUInt32LE(rate, 24); b.writeUInt32LE(rate, 28); b.writeUInt16LE(1, 32); b.writeUInt16LE(8, 34)
  b.write('data', 36); b.writeUInt32LE(rate * seconds, 40)
  return b
}

export class FakeApp {
  /** What is in the folder that the user chooses in the app. */
  modelFolder?: string[]
  recordings: Recording[] = [
    { id: 'long', title: 'Teams call', app: 'teams', startedAt: '2026-03-02T09:00:00Z', endedAt: '2026-03-02T10:00:00Z', timeZone: 'Europe/Berlin', state: 'recorded', warnings: [], transcript: { state: 'done', revision: 1 } },
    { id: 'none', title: 'FaceTime call', app: 'facetime', startedAt: '2026-03-01T15:00:00Z', endedAt: '2026-03-01T15:05:00Z', timeZone: 'Europe/Berlin', state: 'recorded', warnings: [], transcript: { state: 'failed', problem: 'The speech models are missing.' } }
  ]
  status: Status = { state: 'waiting', automatic: true, apps: [{ id: 'com.microsoft.teams2', name: 'Teams', automatic: true, inCall: false, custom: true }], work: { models: 'ready', downloading: [], toDownload: [], hasParakeet: false, queued: [] }, problems: [], changes: 1, live: 'off' }
  transcript: Transcript = { recording: 'long', revision: 1, duration: 3600, partial: false, warnings: [], lines: talk() }
  preferences: Preferences = { transcribe: true, speech: 'automatic', live: true, notifications: true, keeping: { originals: 7, merged: 90 }, openAtLogin: false, summary: { automatic: false } }
  summary: Summary | null = null
  /** What the user answers when the app asks about a new command. */
  approves = true
  /** Until the user has answered. */
  answered: Promise<void> = Promise.resolve()
  live: LiveSegment[] = []
  speakers: RecordingSpeakers = { revision: 1, live: {}, transcript: { s2: { person: 'ann', name: 'Ann', source: 'suggested' } } }
  translations: RecordingTranslations = { revision: 1, live: {}, transcript: {}, left: 0, isWorking: false }
  /** Comes with the live text. */
  spokenTranslations: RecordingTranslations['live'] = {}
  people: Person[] = [
    { id: 'ann', name: 'Ann', recordings: [{ id: 'none', title: 'FaceTime call', startedAt: '2026-03-01T15:00:00Z' }], sample: { recording: 'long', start: 4, end: 5 } },
    { id: 'x', recordings: [{ id: 'long', title: 'Teams call', startedAt: '2026-03-02T09:00:00Z' }] }
  ]
  hits: SearchHit[] = []
  /** The last words still take a moment after the recording. */
  finishing = false
  followed = 0
  /** What came with the last request that had something in it. */
  sent: unknown
  asked: string[] = []
  /** Requests to anywhere but the app. There must never be any. */
  outside: string[] = []
  /** Lets the sound be ready. */
  soundReady: Promise<void> = Promise.resolve()
  private sound = silence(3600)
  private codes = new Set(['good'])

  async attach(page: Page) {
    page.on('console', (m) => { if (m.type() === 'error' && !m.text().includes('403')) this.outside.push(m.text()) })
    page.on('pageerror', (e) => this.outside.push(String(e)))
    await page.route('**', async (route) => {
      const r = route.request()
      const url = new URL(r.url())
      const json = (status: number, value: unknown) => route.fulfill({ status, contentType: 'application/json', body: JSON.stringify(value) })
      if (url.origin !== origin) { this.outside.push(r.url()); return route.abort() }
      if (url.pathname === '/page/key')
        return this.codes.delete(r.postDataJSON().code) ? json(200, { key: 'k' }) : json(409, { error: 'This link was used already.' })
      if (url.pathname.startsWith('/audio/')) {
        const [from, to] = (r.headers().range ?? 'bytes=0-').slice(6).split('-')
        const start = Number(from), end = to ? Number(to) : this.sound.length - 1
        return route.fulfill({ status: 206, contentType: 'audio/wav', headers: { 'Accept-Ranges': 'bytes', 'Content-Range': `bytes ${start}-${end}/${this.sound.length}` }, body: this.sound.subarray(start, end + 1) })
      }
      if (url.pathname.startsWith('/v1/')) {
        if (r.headers().authorization !== 'Bearer k') return json(403, { error: 'Not allowed' })
        const what = `${r.method()} ${url.pathname.slice(4)}`
        if (r.method() !== 'GET') this.asked.push(what)
        if (r.postData()) this.sent = r.postDataJSON()
        // An answer of this fake cannot stay open. Each one ends at once, so the page has to come back for more.
        if (what === 'GET recordings/now/live/events') {
          this.followed++
          return route.fulfill({ contentType: 'text/event-stream', body: `event: all\ndata: ${JSON.stringify({ segments: this.live })}\n\nevent: translated\ndata: ${JSON.stringify(this.spokenTranslations)}\n\nevent: end\ndata: {}\n\n` })
        }
        return this.answer(what, json)
      }
      const file = url.pathname.startsWith('/assets/') || url.pathname === '/icon.svg' ? url.pathname : '/index.html'
      return route.fulfill({ contentType: types[extname(file)], headers: { 'Content-Security-Policy': policy }, body: readFileSync(join(dist, file)) })
    })
  }

  /** Like the app: a new name is a new person. */
  private name({ speaker, revision, name, person, not }: SpeakerChange) {
    const text = revision ? this.speakers.transcript : this.speakers.live
    if (not) return delete text[speaker]
    if (name) this.people = [...this.people, { id: name, name, recordings: [] }]
    text[speaker] = { person: person ?? name!, name: name ?? this.people.find((p) => p.id === person)!.name, source: 'confirmed' }
  }

  private async set(change: Partial<Preferences>) {
    if (change.summary?.command || change.modelHost) await this.answered
    this.preferences = { ...this.preferences, ...change, summary: { ...this.preferences.summary, ...change.summary } }
  }

  private answer(what: string, json: (status: number, value: unknown) => Promise<void>) {
    switch (what) {
      case 'GET recordings/long/live':
      case 'GET recordings/none/live':
      case 'GET recordings/now/live': return json(200, { segments: this.live })
      case 'GET settings': return json(200, this.preferences)
      case 'POST settings':
        if (((this.sent as Partial<Preferences>).summary?.command || (this.sent as Partial<Preferences>).modelHost) && !this.approves) return json(409, { error: 'Nothing was changed.' })
        return this.set(this.sent as Partial<Preferences>).then(() => json(200, this.preferences))
      case 'GET storage': return json(200, {
        models: [
          { id: 'gigaam', name: 'GigaAM v4', purpose: 'Text during and after a call', state: 'installed', bytes: 486273806, fullBytes: 486273806, missingBytes: 0, isOptional: false },
          { id: 'speakers', name: 'Nemotron 3', purpose: 'Who is speaking', state: 'missing', bytes: 0, fullBytes: 200000000, missingBytes: 200000000, isOptional: false },
          { id: 'live-speakers', name: 'Nemotron 3 fast', purpose: 'Who is speaking, during a call', state: 'installed', bytes: 199000000, fullBytes: 199000000, missingBytes: 0, isOptional: false },
          { id: 'voices', name: 'WeSpeaker', purpose: 'Suggesting names by voice', state: 'installed', bytes: 15300000, fullBytes: 15300000, missingBytes: 0, isOptional: false },
          { id: 'parakeet', name: 'Parakeet Ultra', purpose: 'Text after group calls in English', state: this.status.work.hasParakeet ? 'installed' : 'missing', bytes: this.status.work.hasParakeet ? 631000000 : 0, fullBytes: 631000000, missingBytes: this.status.work.hasParakeet ? 0 : 631000000, isOptional: true }
        ],
        modelsFolder: '/Users/x/Library/Application Support/Aforesaid/models', recordings: 2, soundBytes: 700000000, textBytes: 90000,
        recordingsFolder: '/Users/x/Library/Application Support/Aforesaid/recordings', freeBytes: 184000000000
      })
      case 'POST show': return json(200, {})
      case 'GET programs': return json(200, [{ id: 'us.zoom.xos', name: 'Zoom' }])
      case 'POST apps': {
        const app = this.sent as { id: string; name?: string; automatic: boolean }
        const apps = this.status.apps.map((a) => (a.id === app.id ? { ...a, automatic: app.automatic } : a))
        if (app.name) apps.push({ id: app.id, name: app.name, automatic: true, inCall: false, custom: true })
        this.status = { ...this.status, apps }
        return json(200, this.status)
      }
      case 'GET recordings/long/speakers':
      case 'GET recordings/none/speakers':
      case 'GET recordings/now/speakers': return json(200, this.speakers)
      case 'POST recordings/now/speakers':
      case 'POST recordings/long/speakers':
        this.name(this.sent as SpeakerChange)
        return json(200, {})
      case 'GET summary-guide': return json(200, { instructions: 'Begin with a short summary.', examples: [{ name: 'One Writer', command: 'one --no-tools' }] })
      case 'GET recordings/long/summary': return json(200, this.summary)
      case 'POST recordings/long/summary':
        this.summary = { ...this.summary, state: 'queued' }
        return json(200, this.summary)
      case 'POST search': return json(200, { hits: this.hits, more: false, left: 0 })
      case 'GET languages': return json(200, [{ id: 'de', name: 'German', installed: false }, { id: 'en', name: 'English', installed: true }, { id: 'ru', name: 'Russian', installed: true }])
      case 'GET recordings/long/translations':
      case 'GET recordings/none/translations':
      case 'GET recordings/now/translations': return json(200, this.translations)
      case 'POST recordings/now/translations':
      case 'POST recordings/long/translations':
        this.translations = { ...this.translations, to: (this.sent as { to: string }).to || undefined }
        return json(200, {})
      case 'GET people': return json(200, this.people)
      case 'GET people/export': return json(200, { people: [{ id: 'ann', name: 'Ann', voices: [] }] })
      case 'POST people/import':
        this.people = [...this.people, { id: 'eve', name: 'Eve', recordings: [] }]
        return json(200, { added: 1, known: 0 })
      case 'POST people/ann': {
        const { name } = this.sent as { name: string }
        this.people = this.people.map((p) => (p.id === 'ann' ? { ...p, name: name || undefined } : p))
        return json(200, this.people)
      }
      case 'POST people/x/merge':
      case 'DELETE people/x':
        this.people = this.people.filter((p) => p.id !== 'x')
        return json(200, this.people)
      case 'POST check': return json(200, [{ name: 'Microphone', ok: true, detail: 'Allowed.' }, { name: 'Disk space', ok: false, detail: '1 GB free.' }])
      case 'POST models/download':
        this.status = {
          ...this.status,
          work: { ...this.status.work, progress: 0.4, ...((this.sent as { model?: string }).model ? { downloading: ['parakeet'] } : { downloading: ['gigaam'], models: 'downloading' }) }
        }
        return json(200, this.status)
      case 'POST models/import':
        // Nothing is asked here, because the window belongs to the app.
        if (!this.modelFolder) return json(409, { error: 'There are no models for Aforesaid in this folder.' })
        this.status = { ...this.status, work: { ...this.status.work, downloading: this.modelFolder, progress: 0.2 } }
        return json(200, this.status)
      case 'DELETE models/parakeet':
        this.status = { ...this.status, work: { ...this.status.work, hasParakeet: false } }
        return json(200, this.status)
      case 'POST recordings/long/transcribe':
        this.status = { ...this.status, work: { ...this.status.work, queued: ['long'] } }
        return json(200, this.status)
      case 'POST recordings/none/transcribe':
        this.status = { ...this.status, work: { ...this.status.work, queued: ['none'] } }
        return json(200, this.status)
      case 'POST automatic':
        this.status = { ...this.status, automatic: !this.status.automatic }
        return json(200, this.status)
      case 'GET status': return json(200, this.status)
      case 'GET recordings': return json(200, this.recordings)
      case 'GET recordings/long/transcripts/1': return json(200, this.transcript)
      case 'POST recordings/now/listen':
      case 'POST recordings/long/listen':
      case 'POST recordings/none/listen': return this.soundReady.then(() => json(200, { url: '/audio/x', problems: [] }))
      case 'POST start':
        this.status = { ...this.status, state: 'recording', live: 'running', liveRecording: 'now', recording: { ...this.recordings[0]!, id: 'now', title: 'Recording', state: 'recording', startedAt: new Date().toISOString(), endedAt: undefined, transcript: undefined } }
        this.recordings = [this.status.recording!, ...this.recordings]
        return json(200, this.status)
      case 'POST stop':
        this.status = { ...this.status, state: 'waiting', live: this.finishing ? 'running' : 'off', liveRecording: this.finishing ? 'now' : undefined, recording: undefined, work: { ...this.status.work, queued: ['now'] } }
        this.recordings = this.recordings.map((r) => (r.state === 'recording' ? { ...r, state: 'recorded', endedAt: new Date().toISOString(), transcript: { state: 'queued' } } : r))
        return json(200, this.status)
      case 'POST recordings/now':
      case 'POST recordings/long':
        this.recordings = this.recordings.map((r) => (what.endsWith(r.id) ? { ...r, ...(this.sent as object) } : r))
        return json(200, {})
      case 'GET recordings/long/files': {
        const r = this.recordings.find((r) => r.id === 'long')!
        return json(200, {
          folder: '/Users/x/Library/Application Support/Aforesaid/recordings/long',
          speech: 'Parakeet Ultra, because several people spoke mostly English in the live text',
          files: [
            { name: 'merged.m4a', kind: 'merged', bytes: 43_200_000 }, { name: 'mic-01.caf', kind: 'original', bytes: 345_600_000 },
            { name: 'recording.json', kind: 'text', bytes: 640 }, { name: 'remote-01.caf', kind: 'original', bytes: 345_600_000 }
          ],
          originals: r.keepOriginals ? { state: 'kept' } : { state: 'due', at: '2026-03-09T10:00:00Z' },
          merged: r.keepOriginals ? { state: 'withOriginals' } : { state: 'until', at: '2026-04-01T10:00:00Z' }
        })
      }
      case 'DELETE recordings/none':
        this.recordings = this.recordings.filter((r) => r.id !== 'none')
        return json(200, {})
      default: return json(409, { error: `There is no ${what}` })
    }
  }
}

export const test = base.extend<{ app: FakeApp }>({
  app: async ({ page }, use) => {
    const app = new FakeApp()
    await app.attach(page)
    await use(app)
  }
})
