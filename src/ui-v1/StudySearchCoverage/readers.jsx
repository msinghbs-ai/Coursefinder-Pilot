import React, {useEffect, useRef, useState} from 'react'
import {ChevronDown, CircleHelp, RefreshCw} from 'lucide-react'
import {supabase} from '../../lib/supabase'
import {cx} from './styles.js'
import {num, when} from './coverage.js'
import {since} from './claims.js'
import {Sheet} from './panels.jsx'
import {countryName, fieldName, loadReaders, matches, open, QUEUES, stateOf, STATES} from './readers.js'

const TIMEOUT_MS = 60000  // fixed: browser wait for the whole list
const DENIED = ['42501', 'PGRST301', 'PGRST303']

function Cell({cell}) {
  const s = stateOf(cell.state), owner = cell.owner ? cell.owner + (cell.claimed ? ' · since ' + since(cell.claimed) : '') : 'Nobody'
  return <>
    <h3 className={cx('provider-title')}>{cell.name}</h3>
    <div className={cx('meta')}>{fieldName(cell.field)} · {num(cell.courses)} active courses</div>
    <p><span className={cx('tag ' + s.tone)}>{s.label}</span> {s.meaning}</p>
    <dl className={cx('data-list')} data-reader-cell>{[['Cause', cell.cause || 'None'], ['Next step', cell.next || 'None'], ['Courses without this value', num(cell.waiting)], ['Who works on it', owner], ['With', QUEUES[cell.queue] || 'Nobody, nothing is open'],
      ['Stored pages', num(cell.pages)], ['Switched on', cell.on || 'Nothing'], ['Newest draft', cell.draft || 'None'], ['Last proven reading', cell.read ? when(cell.read) : 'None'], ['Last change', cell.changed ? when(cell.changed) : 'None recorded']]
      .map(([k, v]) => <div key={k}><dt>{k}</dt><dd>{v}</dd></div>)}</dl>
    {cell.red && <p>Marked <b>!</b> because nobody has claimed it, or nothing has changed on it for too long.</p>}
  </>
}

function Meanings() {
  return <>
    <p>Every public institution with active courses, and every field that needs a reader. The list is read from the live system when you open it; nothing in it is typed.</p>
    <dl className={cx('explain')}>{Object.entries(STATES).map(([k, s]) => <div key={k}><dt>{s.label}</dt><dd>{s.meaning}</dd></div>)}</dl>
    <p><b>!</b> marks an open cell that nobody has claimed, or on which nothing has changed for the time set in Pipeline settings.</p>
    <p>The list holds more institutions than the table above: it includes public institutes with active courses, such as TAFEs and polytechnics. Its course counts are all courses not closed to international students.</p>
  </>
}

// country and provider are the page's own filters
export function MissingReaders({country, provider, regions}) {
  const [state, setState] = useState({at: 'closed'}), [show, setShow] = useState('all'), [sheet, setSheet] = useState(null)
  const run = useRef(0), box = useRef(null)
  const load = async () => {
    const mine = ++run.current
    setState(old => ({...old, at: 'loading'}))
    try {
      const list = await loadReaders(supabase, AbortSignal.timeout(TIMEOUT_MS))
      if (mine === run.current) setState({at: 'ready', list})
    } catch (error) {
      if (mine === run.current) setState({at: DENIED.includes(error?.code) ? 'denied' : 'failed'})
    }
  }
  useEffect(() => () => { run.current += 1 }, [])
  useEffect(() => { if (box.current) box.current.scrollTop = 0 }, [country, provider, show])
  const list = state.list, lines = (list?.lines || []).filter(l => (!country || l.country === country) && (!provider || l.id === provider))
  const cells = lines.flatMap(l => Object.values(l.cells)), shown = lines.filter(l => show === 'all' || Object.values(l.cells).some(c => matches(c, show)))
  const places = [...new Set(shown.map(l => l.country))].map(iso => ({iso, name: countryName(iso, regions)})).sort((a, b) => a.name.localeCompare(b.name, 'en'))
  const works = part => part.filter(c => c.state === 'works').length
  const present = [...new Set((list?.lines || []).flatMap(l => Object.values(l.cells).map(c => c.state)))], queues = Object.keys(QUEUES)
  return <section className={cx('panel readers')} aria-labelledby="missing-readers" data-missing-readers>
    <div className={cx('panel-top')}>
      <div className={cx('panel-title')}><h2 id="missing-readers">Missing readers</h2><button type="button" className={cx('icon hint')} aria-label="What the states mean" onClick={() => setSheet('help')}><CircleHelp size={16}/></button></div>
      <div className={cx('toolbar')}>
        {list && <label className={cx('select field-select')}><select aria-label="Show cells" value={show} onChange={e => setShow(e.target.value)}>
          <option value="all">Every cell</option><option value="open">Open</option><option value="red">Marked !</option>
          {queues.map(q => <option key={q} value={'queue:' + q}>With: {QUEUES[q]}</option>)}{Object.keys(STATES).filter(s => present.includes(s)).map(s => <option key={s} value={s}>{STATES[s].label}</option>)}
        </select><ChevronDown size={15}/></label>}
        <button type="button" className={cx('btn')} disabled={state.at === 'loading'} onClick={load}>{list && <RefreshCw size={16}/>}{state.at === 'loading' ? 'Reading' : list ? 'Read again' : 'Show the list'}</button>
      </div>
    </div>
    {!list && <p className={cx('readers-note')} role={['failed', 'denied'].includes(state.at) ? 'alert' : 'status'}>{state.at === 'loading' ? 'Reading every institution and field. This takes a few seconds.'
      : state.at === 'denied' ? 'Your session does not have access to this list.' : state.at === 'failed' ? 'The list could not be read. Try again in a moment.'
        : 'Which field no reader can read yet, at which institution, why, and what comes next.'}</p>}
    {list && <>
      <p className={cx('readers-note')} aria-live="polite" data-readers-count><b>{num(works(cells))}</b> of {num(cells.length)} cells work at {num(lines.length)} {lines.length === 1 ? 'institution' : 'institutions'} · <b>{num(cells.filter(open).length)}</b> open, {num(cells.filter(c => c.red).length)} marked ! · read {when(list.at)}</p>
      <div className={cx('table-box')} ref={box} role="region" aria-label="Missing readers by institution and field" tabIndex={0}>
        <table><caption className={cx('sr')}>State of the reader for each institution and field</caption>
          <colgroup><col className={cx('name-col')}/>{list.fields.map(f => <col key={f}/>)}</colgroup>
          <thead><tr><th scope="col">Institution</th>{list.fields.map(f => <th scope="col" key={f}>{fieldName(f)}</th>)}</tr></thead>
          {places.map(p => {
            const here = lines.filter(l => l.country === p.iso), rows = shown.filter(l => l.country === p.iso)
            return <tbody key={p.iso}>
              <tr className={cx('aggregate')}><th scope="rowgroup"><span className={cx('all-title')}>{p.name}<span>{num(rows.length)}</span></span></th>{list.fields.map(f => <td key={f} title={fieldName(f) + ' works at ' + works(here.map(l => l.cells[f])) + ' of ' + here.length}>{works(here.map(l => l.cells[f]))} / {here.length}</td>)}</tr>
              {rows.map(l => <tr key={l.id}><th scope="row"><span className={cx('reader-name')}>{l.name}<small>{num(l.courses)} courses</small></span></th>{list.fields.map(f => {
                const c = l.cells[f], s = stateOf(c.state)
                return <td key={f}>{matches(c, show) ? <button type="button" className={cx('heat reader-cell ' + s.tone)} data-state={c.state} aria-label={l.name + ', ' + fieldName(f) + ': ' + s.label + (c.red ? ', nobody works on it or it stands still' : '')} title={c.cause || s.label} onClick={() => setSheet(c)}>{s.label}{c.red && <b aria-hidden="true">!</b>}</button>
                  : <span className={cx('heat empty')} aria-label={fieldName(f) + ': not in this selection'}>·</span>}</td>
              })}</tr>)}
            </tbody>
          })}
        </table>
        {!shown.length && <div className={cx('empty-state')}><strong>No cell in this selection</strong>{show !== 'all' && <button type="button" className={cx('text-btn')} onClick={() => setShow('all')}>Show every cell</button>}</div>}
      </div>
      {['failed', 'denied'].includes(state.at) && <p className={cx('readers-note')} role="alert">The list could not be read again.</p>}
    </>}
    {sheet && <Sheet title={sheet === 'help' ? 'What the states mean' : 'Reader of one field'} close={() => setSheet(null)}>{sheet === 'help' ? <Meanings/> : <Cell cell={sheet}/>}</Sheet>}
  </section>
}
