// CF-247 UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42, admin PR 3876): the retired words (Layer 2/3, Layer 3,
// Build & enrich, Enrich fields, Enrichment plan, Adapter) are never drawn. Names the server still sends with one of them
// (a job or task title, a stage, a service, an area) are shown in today's words. Display only: the stored data, keys and
// codes are unchanged, and nothing here is sent back to the server.
const SHOWN = [
  [/Layer 2\/3/g, 'Readers'],
  [/Build & enrich/g, 'Readers'],
  [/\bLayer 3 AI validation\b/g, 'AI validation'],
  [/\bLayer 3 AI\b/g, 'AI validation'],
  [/\bLayer 3\b/g, 'AI validation'],
  [/Enrich fields/g, 'Field fill'],
  [/Enrichment plan/g, 'Field fill plan'],
  [/\benrichment plan/g, 'field fill plan'],
  [/\(adapter_title\)/g, '(title read by the reader)'],
  [/\bAn adapter\b/g, 'A reader'],
  [/\ban adapter\b/g, 'a reader'],
  [/\bAdapters\b/g, 'Readers'],
  [/\badapters\b/g, 'readers'],
  [/\bAdapter\b/g, 'Reader'],
  [/\badapter\b/g, 'reader'],
]

export const shownWords = (text) => (typeof text === 'string' ? SHOWN.reduce((s, [rx, word]) => s.replace(rx, word), text) : text)
