import React from 'react'
import { RegBadge, ProviderLine } from './ui.jsx'
import { Caution } from './CourseNotes.jsx'

// s1222: the compact List view row, shared by Courses, Saved courses and Entry Requirements. Only values the platform holds are shown;
// "Not recorded" stays inside Course details.
export const ListHead = ({ extra }) => (
  <div className="list-row list-head" aria-hidden="true">
    <span>Course</span><span>Level</span><span>Location</span><span>Length</span><span>{extra || 'Tuition per year'}</span><span />
  </div>
)

// s1791: notes = the course's counsellor cautions ({ fee, intake, link }); the fee caution sits under the fee, the start-date and
// course-link cautions on a line of their own under the row
export function CourseRow({ c, level, place, length, fee, children, lead, match, rowProps, notes }) {
  const below = [...(notes?.intake || []), ...(notes?.link || [])]
  return (
    <div className="list-row" role="listitem" {...(rowProps || {})}>
      <div className="lr-main">
        {lead}
        <div>
          <div className="title-row"><strong className="lr-title">{c.title}</strong><RegBadge r={c.regulator} /></div>
          <ProviderLine name={c.provider_name} as="span" className="muted small" />
        </div>
      </div>
      <span className="lr-cell" data-k="Level">{level || ''}</span>
      <span className="lr-cell" data-k="Location">{place || ''}</span>
      <span className="lr-cell" data-k="Length">{length || ''}</span>
      <span className="lr-cell" data-k="Tuition per year">{fee || ''}{notes?.fee?.length > 0 && <Caution lines={notes.fee} className="small" />}</span>
      <div className="actions lr-actions">{children}{match}</div>
      {below.length > 0 && <div className="lr-notes"><Caution lines={below} className="small" /></div>}
    </div>
  )
}
