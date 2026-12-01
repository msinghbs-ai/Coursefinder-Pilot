import React, { useState } from 'react'
import { useProviderLogo } from '../lib/logos.js'
import { initials } from '../lib/format.js'

// s1527 (Step 1.1): the provider's real logo, or the two-letter tile when no logo is held or the image fails to load.
export function ProviderLogo({ courseId, providerId, name, size = '' }) {
  const url = useProviderLogo({ courseId, providerId })
  const [failed, setFailed] = useState(false)
  const cls = `logo-tile${size ? ` ${size}` : ''}`
  if (url && !failed) {
    return <span className={`${cls} has-img`} aria-hidden="true"><img src={url} alt="" loading="lazy" decoding="async" referrerPolicy="no-referrer" onError={() => setFailed(true)} /></span>
  }
  return <span className={cls} aria-hidden="true">{initials(name)}</span>
}
