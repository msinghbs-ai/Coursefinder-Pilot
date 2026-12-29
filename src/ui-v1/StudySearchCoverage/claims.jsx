import React from 'react'
import {cx} from './styles.js'
import {claimText} from './claims.js'

// "Nobody" only when the claims were read and there is none for the university. A failed read never says "Nobody".
export function ClaimLine({claims, provider}) {
  if (!claims) return null
  const list = claims.get(provider) || []
  if (!list.length) return <span className={cx('claim none')} data-claim="none">Working now: Nobody</span>
  const all = list.map(c => claimText(c)).join('; ')
  return <span className={cx('claim')} data-claim="open" title={all}>Working now: {claimText(list[0])}{list.length > 1 && <> · and {list.length - 1} more</>}</span>
}

export function ClaimList({claims, provider}) {
  const list = claims?.get(provider) || []
  return <><h3>Who is working this university now</h3>
    {!claims ? <p className={cx('meta')} data-claims-unread>Not available. The claims could not be read.</p>
      : list.length ? <ul className={cx('claims')} data-claims>{list.map(c => <li key={c.lane + c.field + c.at}>{claimText(c)}</li>)}</ul>
        : <p data-claims>Nobody</p>}</>
}
