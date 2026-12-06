import React, { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react'
import { rpc } from '../lib/api.js'
import { readLocalPrefs, writeLocalPrefs, mergePrefs, normalisePrefs, applyTheme, deviceTheme } from '../lib/prefs.js'

// Personal settings for the signed-in person: theme and menu. This browser's copy loads at once; the server copy (contract C11,
// public.admin_prefs_v1) is read after and wins, and every change is written to both. Until C11 is released the server calls
// answer "not switched on yet" and are ignored, so the settings are kept in this browser only.
const PrefsContext = createContext(null)
export const usePrefs = () => useContext(PrefsContext)

export function PrefsProvider({ userId, children }) {
  const [prefs, setPrefs] = useState(() => readLocalPrefs(userId))
  const [server, setServer] = useState('checking') // checking | on | off
  const latest = useRef(prefs)
  latest.current = prefs

  useEffect(() => { applyTheme(prefs.theme || deviceTheme()) }, [prefs.theme])

  useEffect(() => {
    let live = true
    rpc('admin_prefs_v1', { p_args: {} })
      .then(r => {
        if (!live) return
        setServer('on')
        const merged = mergePrefs(latest.current, r?.prefs ?? r)
        setPrefs(merged); writeLocalPrefs(userId, merged)
      })
      .catch(() => { if (live) setServer('off') })
    return () => { live = false }
  }, [userId])

  const update = useCallback(patch => {
    setPrefs(prev => {
      const next = normalisePrefs({ ...prev, ...patch, nav: { ...prev.nav, ...(patch.nav || {}) } })
      writeLocalPrefs(userId, next)
      if (server !== 'off') rpc('admin_prefs_v1', { p_args: { theme: next.theme, nav: next.nav } }).catch(() => {}) // best effort; the local copy stands
      return next
    })
  }, [userId, server])

  const value = useMemo(() => ({ prefs, update, theme: prefs.theme || deviceTheme(), synced: server === 'on' }), [prefs, update, server])
  return <PrefsContext.Provider value={value}>{children}</PrefsContext.Provider>
}

// Light / Dark switch for the top bar. The choice is the person's own and is remembered (see PrefsProvider).
export function ThemeSwitch() {
  const { theme, update, synced } = usePrefs()
  return (
    <span className="theme-switch" role="group" aria-label="Colour mode" title={synced ? 'Saved to your account' : 'Saved in this browser'} data-theme-switch>
      <button type="button" aria-pressed={theme === 'light'} onClick={() => update({ theme: 'light' })}>Light</button>
      <button type="button" aria-pressed={theme === 'dark'} onClick={() => update({ theme: 'dark' })}>Dark</button>
    </span>
  )
}
