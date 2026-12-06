// Personal settings of the new Admin (Platform Admin 4 Dec 2026 11:49: "dark mode and light mode … remember user based settings").
// Kept per person: the theme (light or dark) and the menu (pins, the open group, whether All screens shows).
//
// Where they are kept:
//  1. On the server, per account, once contract C11 (public.admin_prefs_v1) is released: the same choice on every device.
//  2. In this browser, per account (always): instant on load, and the fallback while C11 is not released.
// The server copy wins when both exist. Before anyone signs in, the sign-in page uses the theme last chosen on this device,
// else the device's own light or dark setting.
// Pure helpers first (a spec runs them); browser and network code is wrapped so a blocked store never breaks the Admin.

export const THEMES = ['light', 'dark']
export const DEFAULT_PREFS = { theme: null, nav: { pins: [], open: 'frequent', allOpen: false } }

export function resolveTheme(saved, systemPrefersDark) {
  return THEMES.includes(saved) ? saved : systemPrefersDark ? 'dark' : 'light'
}

// Clean anything read from storage or the server into the known shape (unknown keys and bad values dropped).
export function normalisePrefs(raw) {
  const v = raw && typeof raw === 'object' ? raw : {}
  const n = v.nav && typeof v.nav === 'object' ? v.nav : {}
  return {
    theme: THEMES.includes(v.theme) ? v.theme : null,
    nav: {
      pins: Array.isArray(n.pins) ? n.pins.filter(x => typeof x === 'string').slice(0, 20) : [], // fixed: size guard only; nav.js limits pins
      open: typeof n.open === 'string' ? n.open : 'frequent',
      allOpen: n.allOpen === true,
    },
  }
}

// Server values win over this browser's, key by key, so a choice made on another device applies here.
export function mergePrefs(local, server) {
  const l = normalisePrefs(local), s = normalisePrefs(server)
  const has = server && typeof server === 'object'
  return {
    theme: s.theme || l.theme,
    nav: has && server.nav && typeof server.nav === 'object' ? s.nav : l.nav,
  }
}

const userKey = id => `studysearch-admin-prefs:${id || 'anon'}`
const DEVICE_THEME_KEY = 'studysearch-admin-theme' // the last theme chosen on this device, for the sign-in page

export function readLocalPrefs(userId) {
  try { return normalisePrefs(JSON.parse(localStorage.getItem(userKey(userId)) || '{}')) } catch { return normalisePrefs({}) }
}
export function writeLocalPrefs(userId, prefs) {
  try {
    localStorage.setItem(userKey(userId), JSON.stringify(prefs))
    if (prefs.theme) localStorage.setItem(DEVICE_THEME_KEY, prefs.theme)
  } catch { /* storage blocked: the choice lasts for this visit only */ }
}
export function deviceTheme() {
  let saved = null
  try { saved = localStorage.getItem(DEVICE_THEME_KEY) } catch { /* ignored */ }
  const dark = typeof matchMedia === 'function' && matchMedia('(prefers-color-scheme: dark)').matches
  return resolveTheme(saved, dark)
}
export function applyTheme(theme) {
  if (typeof document !== 'undefined') document.documentElement.dataset.theme = THEMES.includes(theme) ? theme : 'light'
}
