import React from 'react'

// Sign-in side panel for the new Admin. Wording only: no figure from the platform.
export default function BrandPanel() {
  return (
    <aside className="brand-panel">
      <div className="brand-top"><img src="/brand/study-square-logo-light.png" alt="Study Square, International Education Advisors" width="240" height="58" /><span className="brand-sub">StudySearch Admin</span></div>
      <div className="brand-body">
        <h2>Run the platform from declared state.</h2>
        <ul>
          <li><span className="tick">✓</span><span><strong>Universities and mappings.</strong> Draft, qualified and active versions, with their evidence.</span></li>
          <li><span className="tick">✓</span><span><strong>Jobs and spend.</strong> Every container job, its label, progress and cost.</span></li>
          <li><span className="tick">✓</span><span><strong>Catalogue, Portal and access.</strong> The catalogue, the Portal's settings and branches, and who can sign in.</span></li>
          <li><span className="tick">✓</span><span><strong>Approvals stay gated.</strong> Activation and roll-back remain the Platform Admin's.</span></li>
        </ul>
      </div>
      <p className="brand-foot">Same sign-in and roles as the current Admin.</p>
    </aside>
  )
}
