import React from 'react'
import { createRoot } from 'react-dom/client'
import App from './App.jsx'
import './styles.css'
import { installChunkReloadGuard } from './lib/chunkReload.js'
import { applyTheme, deviceTheme } from './lib/prefs.js'

applyTheme(deviceTheme()) // the sign-in page and first paint use this device's last choice; the person's own setting follows on sign-in
installChunkReloadGuard() // s1203: a tab left open across a deploy reloads once instead of breaking

createRoot(document.getElementById('root')).render(<App />)
