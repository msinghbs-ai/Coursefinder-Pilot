import React, { createContext, useContext, useEffect, useMemo, useState, useCallback } from 'react'
import { rpc } from './api.js'
import { setDisplayZone } from './time.js'  // s1471 S6a

// Settings and lookups come from the database (G2 and s930): no limit, destination or market is written into the screens.
const PortalContext = createContext(null)
export const usePortal = () => useContext(PortalContext)

const prefsKey = id => `studysearch-portal-prefs:${id || 'anon'}`
function readPrefs(id) { try { const v = JSON.parse(localStorage.getItem(prefsKey(id)) || '{}'); return v && typeof v === 'object' ? v : {} } catch { return {} } }
function writePrefs(id, value) { try { localStorage.setItem(prefsKey(id), JSON.stringify(value)) } catch { /* a light per-person convenience; ignored if the browser blocks storage */ } }

export function PortalProvider({ userId, children }) {
  const [state, setState] = useState({ loading: true, error: '', settings: {}, lookups: { destinations: [], markets: [] }, context: null, looks: null })
  const [prefs, setPrefs] = useState(() => readPrefs(userId))

  // s1471 (S6a/S7a): the person's context (display time zone, quick-select countries) comes from public.portal_context_v1. If it cannot answer (for example
  // before the database release), the Portal keeps working: instants show in UTC labelled as such, and the quick-select row is the priority setting.
  useEffect(() => {
    let live = true
    // s1480 (Mockup v2): the colour themes offered are the portal setting "themes" and the person's choice is kept on the server (s1210); with {}
    // portal_prefs_save_v1 only reads them back (it writes nothing). No theme list is written into the Portal.
    Promise.all([rpc('portal_settings_v1'), rpc('portal_lookups_v1'), rpc('portal_context_v1').catch(() => null), rpc('portal_prefs_save_v1', { p_args: {} }).catch(() => null)])
      .then(([settings, lookups, context, looks]) => {
        if (!live) return
        setDisplayZone(context?.display?.timezone)
        setState({ loading: false, error: '', settings: settings || {}, lookups: lookups || { destinations: [], markets: [] }, context: context || null,
          looks: looks ? { theme: looks.theme || null, themes: Array.isArray(looks.themes) ? looks.themes : [] } : null })
      })
      .catch(e => { if (live) setState(s => ({ ...s, loading: false, error: e.message })) })
    return () => { live = false }
  }, [])

  // s1471: save a preference on the server (time zone, pinned student countries) and take the context it returns
  const savePrefs = useCallback(args => rpc('portal_prefs_save_v1', { p_args: args }).then(r => {
    setDisplayZone(r?.timezone_effective)
    setState(s => !s.context ? s : { ...s, context: { ...s.context,
      display: { ...s.context.display, timezone: r?.timezone_effective, timezone_source: r?.timezone_source },
      quick_select: { ...s.context.quick_select, student_countries: r?.quick_select || [], pinned_student_countries: r?.pinned_student_countries || [], max: r?.quick_select_max } } })
    return r
  }), [])

  // s1529: the Platform Admin's destination tabs (portal setting destination_tabs, in order); none listed = every destination the data holds
  const tabCodes = Array.isArray(state.settings?.destination_tabs) ? state.settings.destination_tabs : []
  const allDest = state.lookups.destinations || []
  const destinations = tabCodes.length ? tabCodes.map(c => allDest.find(d => d.code === c)).filter(Boolean) : allDest
  // A saved destination that is no longer live falls back to All.
  const studyIn = destinations.some(d => d.code === prefs.studyIn) ? prefs.studyIn : ''

  const update = useCallback(patch => setPrefs(p => { const next = { ...p, ...patch }; writePrefs(userId, next); return next }), [userId])
  const qs = state.context?.quick_select
  const priority = Array.isArray(qs?.student_countries) ? qs.student_countries
    : Array.isArray(state.settings.priority_source_countries) ? state.settings.priority_source_countries : []
  const pins = Array.isArray(qs?.pinned_student_countries) ? qs.pinned_student_countries : []
  const togglePin = useCallback(code => savePrefs({ pinned_student_countries: pins.includes(code) ? pins.filter(c => c !== code) : [...pins, code] }), [pins, savePrefs])
  const timezone = state.context?.display?.timezone || null
  // s1529: the person's own choice, else the portal setting default_view
  const view = prefs.view === 'list' || prefs.view === 'cards' ? prefs.view : (state.settings?.default_view === 'list' ? 'list' : 'cards')
  // s1480 (Mockup v2): the person's saved theme, else the first in the portal setting "themes" (the database default)
  const themes = state.looks?.themes || []
  const theme = state.context?.display?.theme || state.looks?.theme || themes[0] || null
  const setTheme = useCallback(code => savePrefs({ theme: code }).then(r => setState(s => ({ ...s,
    looks: { theme: r?.theme || code, themes: Array.isArray(r?.themes) ? r.themes : (s.looks?.themes || []) },
    context: s.context ? { ...s.context, display: { ...s.context.display, theme: r?.theme || code } } : s.context }))), [savePrefs])
  const value = useMemo(() => ({
    ...state, destinations, markets: state.lookups.markets || [], studyIn, market: prefs.market || '',
    setStudyIn: code => update({ studyIn: code }), setMarket: code => update({ market: code === '__divider' ? '' : code }),
    priority, view, setView: v => update({ view: v === 'list' ? 'list' : 'cards' }),  // s1222: pinned countries; Cards or List kept per person
    // s1471: personal pins (server-side), the quick-select limit, the display time zone and its source, and saving them
    pins, togglePin: state.context ? togglePin : null, quickMax: qs?.max || null,
    timezone, timezoneSource: state.context?.display?.timezone_source || null, setTimezone: tz => savePrefs({ timezone: tz || '' }),
    defaultTimezone: state.context?.display?.default_timezone || null,  // s1855: the branch default (setting portal.default_timezone)
    theme, themes, setTheme,
  }), [state, destinations, studyIn, prefs.market, update, priority, view, pins, togglePin, qs, timezone, savePrefs, theme, themes, setTheme])
  return <PortalContext.Provider value={value}>{children}</PortalContext.Provider>
}

// A server-paged list: filters reset the list, "Show more" appends the next page.
export function usePagedList(name, args, enabled = true) {
  const key = JSON.stringify(args)
  const [s, setS] = useState({ items: [], total: 0, page: 0, facets: {}, loading: enabled, more: false, error: '', unavailable: false })
  const [reload, setReload] = useState(0)

  const fetchPage = useCallback((page, replace, isLive) => {
    return rpc(name, { p_args: { ...args, page } })
      .then(r => { if (isLive()) setS(old => ({ items: replace ? r.items : [...old.items, ...r.items], total: r.total, page: r.page, facets: r.facets || {}, loading: false, more: false, error: '', unavailable: false })) })
      .catch(e => { if (isLive()) setS(old => ({ ...old, loading: false, more: false, error: e.message, unavailable: e.kind === 'missing' })) })
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [name, key])

  useEffect(() => {
    if (!enabled) return undefined
    let live = true
    setS(old => ({ ...old, items: [], loading: true, error: '' }))
    fetchPage(1, true, () => live)
    return () => { live = false }
  }, [fetchPage, enabled, reload])

  const showMore = () => { setS(o => ({ ...o, more: true })); fetchPage(s.page + 1, false, () => true) }
  return { ...s, hasMore: s.items.length < s.total, showMore, retry: () => setReload(n => n + 1) }
}

// A short pause while typing, so each key press is not a database call. A typing convenience, not an operating value.
export function useDebounced(value, ms = 300) { // fixed: typing pause in the browser
  const [v, setV] = useState(value)
  useEffect(() => { const t = setTimeout(() => setV(value), ms); return () => clearTimeout(t) }, [value, ms])
  return v
}
