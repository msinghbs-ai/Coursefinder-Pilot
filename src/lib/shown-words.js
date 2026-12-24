// CF-247 UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42, admin PR 3876): the retired words (Layer 2/3, Layer 3,
// Build & enrich, Enrich fields, Enrichment plan, Adapter) are never drawn. Names the server still sends with one of them
// (a job or task title, a stage, a service, an area) are shown in today's words. Display only: the stored data, keys and
// codes are unchanged, and nothing here is sent back to the server.
// COORD-S1 UI-7 (spec Amendment 2 D2): every pipeline use of "Enrich" is shown in today's words. Kept, because they are names: the
// product tier "Enriched description", and "Apollo contact enrichment" and "Licensed enrichment" (outside names).
const EXACT = { 'Enrichment': 'Field fill', 'Pipeline and enrichment': 'Pipeline and reading', 'Missing enrichment fields': 'Missing fields' }
const SHOWN = [
  [/Enrichment queued/g, 'Reading queued'],
  [/Enrichment processing/g, 'Reading in progress'],
  [/Enriching courses/g, 'Filling course fields'],
  [/Enrich courses/g, 'Fill course fields'],
  [/Admit and enrich\b/g, 'Admit and fill course fields'],
  [/Admitted and enriched/g, 'Admitted, and course fields filled'],
  [/Enrich review/g, 'Fill review'],
  [/Pipeline settings › Enrichment/g, 'Pipeline settings › Field fill'],
  [/Not yet enriched/g, 'Not yet read'],
  [/Layer 2\/3/g, 'Readers'],
  [/Build & enrich/g, 'Readers'],
  [/\bLayer 3 AI validation\b/g, 'AI validation'],
  [/\bLayer 3 AI\b/g, 'AI validation'],
  [/\bLayer 3\b/g, 'AI validation'],
  [/\bLayer 2 (to|and) 4\b/g, 'Reader and Layer 4'],
  [/\bLayer 2\b/g, 'Readers'], // UI-Untether-Cleanup: the reading layer is UniScout, UniFinder and UniRead
  [/Enrich fields/g, 'Field fill'],
  [/Enrichment plan/g, 'Field fill plan'],
  [/\benrichment plan/g, 'field fill plan'],
  // CF-247 UI-V743-Wording (COORD-S1 release 148 item 3, exit criterion 5): the rest of the server's settings and job texts. The two outside
  // names ("Apollo contact enrichment", "Licensed enrichment") are kept; a setting key (enrich.focus_top_n) is a code, not a word.
  [/Enrichment coverage/g, 'Field fill coverage'],
  [/\benrichment coverage/g, 'field fill coverage'],
  [/Enrich items/g, 'Field fill items'],
  [/\benrichment (queue|items|category)/g, 'field fill $1'],
  [/source-backed enrichment/g, 'source-backed field fill'],
  [/(?<![Cc]ontact |[Ll]icensed )(?<![\w.-])enrichment(?![\w.-])/g, 'field fill'],
  [/(?<![Cc]ontact |[Ll]icensed )(?<![\w.-])Enrichment(?![\w.-])/g, 'Field fill'],
  [/(?<![\w.-])enrich(?![\w.-])/g, 'fill'],
  [/(?<![\w.-])Enrich(?![\w.-])/g, 'Fill'],
  [/\(adapter_title\)/g, '(title read by the reader)'],
  [/\bAn adapter\b/g, 'A reader'],
  [/\ban adapter\b/g, 'a reader'],
  [/\bAdapters\b/g, 'Readers'],
  [/\badapters\b/g, 'readers'],
  [/\bAdapter\b/g, 'Reader'],
  [/\badapter\b/g, 'reader'],
]

export const shownWords = (text) => (typeof text === 'string' ? (EXACT[text] ?? SHOWN.reduce((s, [rx, word]) => s.replace(rx, word), text)) : text)
