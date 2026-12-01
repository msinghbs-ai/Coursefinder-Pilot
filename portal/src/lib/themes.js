// s1480 (S2-Portal-UI, Mockup v2: "A 'Study Square (logo colours)' theme is the default; the other five themes are kept and the user can still
// change them"). Colour themes only: each sets the Portal's colour variables on the shell. The Study Square colours are sampled from the logo
// file (red #CC2034, charcoal #484445). The choice is a light per-person convenience kept with the person's other Portal preferences.
export const THEMES = [
  { code: 'study-square', label: 'Study Square (logo colours)' },
  { code: 'indigo', label: 'Indigo' },
  { code: 'ocean', label: 'Ocean and coral' },
  { code: 'forest', label: 'Forest and amber' },
  { code: 'plum', label: 'Plum and rose' },
  { code: 'graphite', label: 'Graphite and blue' },
]
export const DEFAULT_THEME = 'study-square'
export const themeOf = code => (THEMES.some(t => t.code === code) ? code : DEFAULT_THEME)
