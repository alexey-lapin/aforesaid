export const keys = {
  status: ['status'] as const,
  recordings: ['recordings'] as const,
  preferences: ['preferences'] as const,
  storage: ['storage'] as const,
  programs: ['programs'] as const,
  files: ['files'] as const,
  speakers: ['speakers'] as const,
  translations: ['translations'] as const,
  summaries: ['summaries'] as const,
  summaryTools: ['summary-tools'] as const,
  search: ['search'] as const,
  languages: ['languages'] as const,
  people: ['people'] as const,
  transcript: (id: string) => ['transcript', id] as const,
  live: (id: string) => ['live', id] as const,
  sound: (id: string) => ['sound', id] as const
}
