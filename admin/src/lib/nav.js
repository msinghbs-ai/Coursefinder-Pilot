// Simple menu (design v1.2, Platform Admin 4 Dec 2026 11:40): a short "Frequent" list, with "All screens" expanding to every screen
// the person may open, grouped by section. People pin their own frequent screens; until they do, a default for their role applies.
// Pure functions (no browser code) so a spec can run them; the browser storage helpers below are wrapped and optional.

// Default frequent screens, in order. Screens the role cannot open drop out, so each role gets its own short list:
// Platform Admin 8, PIM Admin 6, Curator and Pipeline Operator 5.
export const FREQUENT_DEFAULT = ['home', 'courses', 'providers', 'scholarships', 'layer4', 'mappings', 'jobs', 'users', 'portal-settings']
export const FREQUENT_DEFAULT_MAX = 8 // fixed: menu length rule (a short list is the point of this menu), not an operating value
export const FREQUENT_MAX = 10        // fixed: the most a person may pin, so one more pin fits beside the default

// visible: screens the person may open (in register order). pins: their own pinned ids, in the order pinned.
// The current screen is added at the end when it is not already in the list, so the menu always shows where you are.
export function frequentScreens(visible, pins, currentId) {
  const byId = new Map(visible.map(s => [s.id, s]))
  const source = Array.isArray(pins) && pins.length ? pins : FREQUENT_DEFAULT
  const list = source.map(id => byId.get(id)).filter(Boolean).slice(0, source === FREQUENT_DEFAULT ? FREQUENT_DEFAULT_MAX : FREQUENT_MAX)
  if (currentId && byId.has(currentId) && !list.some(s => s.id === currentId)) list.push({ ...byId.get(currentId), current: true })
  return list
}

// Pinning the first screen starts from the role default, so pinning one more does not empty the list.
export function togglePin(pins, id, visible) {
  const visibleIds = new Set(visible.map(s => s.id))
  const base = Array.isArray(pins) && pins.length ? pins.filter(x => visibleIds.has(x)) : FREQUENT_DEFAULT.filter(x => visibleIds.has(x)).slice(0, FREQUENT_DEFAULT_MAX)
  if (base.includes(id)) return base.filter(x => x !== id)
  return base.length >= FREQUENT_MAX ? base : [...base, id]
}

export const isPinned = (pins, id, visible) => frequentScreens(visible, pins, null).some(s => s.id === id)

// Folding (Platform Admin 11:42, "avoid the nav vertical scroll bar"): Frequent and each section fold on their own, and only one group
// is open at a time (an accordion), so the open menu stays within the window. Opening a group closes the one that was open;
// clicking the open group closes it. Frequent is open on first use.
export const FREQUENT_GROUP = 'frequent'
export const openGroup = (current, group) => (current === group ? '' : group)

// Pins, the open group and whether All screens shows are personal settings, kept by lib/prefs.js with the theme.
