// s1480 (S2-Portal-UI, Mockup v2): the words shown for each colour theme code. Which themes are offered, and the default (the first), come from the
// portal setting "themes" (s1210, G2); a code this file does not name is shown by its code. The Study Square theme (code "studysquare", the logo's
// red #CC2034 and charcoal #484445) is offered and becomes the default when the setting lists it first. Codes are letters only (s1210 check).
const LABELS = {
  studysquare: 'Study Square (logo colours)',
  indigo: 'Indigo',
  ocean: 'Ocean and coral',
  forest: 'Forest and amber',
  plum: 'Plum and rose',
  graphite: 'Graphite and blue',
}
export const themeLabel = code => LABELS[code] || String(code || '').replace(/^./, c => c.toUpperCase())
