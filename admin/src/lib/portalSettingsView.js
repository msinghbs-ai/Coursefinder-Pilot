// Pure display and editing rules for Portal › Portal settings & branding (live backend public.admin_portal_settings_v1, s1529).
// The server owns the settings, their kinds, defaults and validation; these helpers only turn values into form text and back.

// Section order and names on the screen. A section the server adds later still shows, under its own code.
export const SECTION_ORDER = ['brand', 'display', 'footer']
export const SECTION_LABEL = { brand: 'Brand identity and header', display: 'Display', footer: 'Footer and disclaimers' }

export function groupSettings(settings) {
  const list = Array.isArray(settings) ? settings : []
  const codes = [...new Set(list.map(s => s.section || 'other'))]
  codes.sort((a, b) => (SECTION_ORDER.indexOf(a) + 1 || 99) - (SECTION_ORDER.indexOf(b) + 1 || 99))
  return codes.map(code => ({ code, label: SECTION_LABEL[code] || code, items: list.filter(s => (s.section || 'other') === code) }))
}

export const isLinkList = s => s?.kind === 'list' && /_links$/.test(String(s.key || ''))

// The value being edited: the draft when there is one, else the published value.
export const current = s => (s && s.draft !== null && s.draft !== undefined ? s.draft : s?.value)

// Lists are edited as text: links one per line "Label | https://…"; other lists comma-separated.
export function toText(s, value = current(s)) {
  if (s?.kind !== 'list') return value === null || value === undefined ? '' : String(value)
  const arr = Array.isArray(value) ? value : []
  if (isLinkList(s)) return arr.map(x => `${x?.label ?? ''} | ${x?.url ?? ''}`).join('\n')
  return arr.join(', ')
}

export function fromText(s, text) {
  if (s?.kind === 'boolean') return Boolean(text)
  if (s?.kind !== 'list') return String(text ?? '')
  const raw = String(text ?? '')
  if (isLinkList(s)) {
    return raw.split('\n').map(l => l.trim()).filter(Boolean).map(l => {
      const i = l.indexOf('|')
      return i < 0 ? { label: l, url: '' } : { label: l.slice(0, i).trim(), url: l.slice(i + 1).trim() }
    })
  }
  return raw.split(',').map(x => x.trim()).filter(Boolean)
}

export const same = (a, b) => JSON.stringify(a ?? null) === JSON.stringify(b ?? null)
export const drafted = settings => (Array.isArray(settings) ? settings : []).filter(s => s.draft !== null && s.draft !== undefined && !same(s.draft, s.value))
export const isColour = s => /_color_/.test(String(s?.key || ''))
export const COLOUR_RE = /^#[0-9A-Fa-f]{6}$/
