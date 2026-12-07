// CF-247 s1799 test harness: renders the shared GlobalQualifications block alone, with the provider and country from the address.
import React from 'react'
import { createRoot } from 'react-dom/client'
import GlobalQualifications from '../../../src/GlobalQualifications.jsx'

const q = new URLSearchParams(location.search)
createRoot(document.getElementById('root')).render(
  <GlobalQualifications providerId={q.get('provider') || ''} country={q.get('country') || ''} courseId={q.get('course') || null}/>
)
