import React from 'react'
import { cx } from './styles.js';
import { useState, useEffect } from "react";
import { ChevronDown, Download, Filter, X, Timer, Info } from "lucide-react";
import { num, rate } from "./coverage.js";
import { feeds, causes, colours, aggregateOps, duration, hourlyCsv, bucketLabel } from "./operations.js";
import { Sheet } from "./panels.jsx";
function saveHours(rows, hours, field, age) {
    const href = URL.createObjectURL(new Blob(["\uFEFF" + hourlyCsv(rows, hours, field, age)], { type: "text/csv;charset=utf-8" }));
    const a = document.createElement("a");
    a.href = href;
    a.download = "StudySearch-hourly-" + rows[0].measured_at.slice(0, 13).replaceAll(":", "") + "Z.csv";
    a.click();
    setTimeout(() => URL.revokeObjectURL(href), 1500);
}
export function Activity({ rows, at, tracked, onPick }) {
    const [hours, setHours] = useState(24), [field, setField] = useState(-1), [show, setShow] = useState(false);
    const [focus, setFocus] = useState(null), [hover, setHover] = useState(null);
    const [measure, setMeasure] = useState("admitted");
    const reportHour = at.slice(0, 13);
    useEffect(() => { setFocus(null); setHover(null); }, [reportHour]);
    const report = aggregateOps(rows, hours, field, null), chosen = focus === null ? report : aggregateOps(rows, hours, field, focus);
    const { all, series } = chosen;
    const max = Math.max(1, ...report.bins.map(b => b.all[measure]));
    const scale = Math.pow(10, Math.max(0, Math.floor(Math.log10(max)) - 1));
    const ceil = Math.ceil(max / (2 * scale)) * 2 * scale;
    const pointed = report.bins.find(b => b.age === (hover ?? focus));
    const ranked = [...causes].sort((a, b) => all[b.key] - all[a.key]);
    const top = ranked.filter(c => all[c.key] > 0).slice(0, 4);
    const full = report.bins[hours - 2], prior = report.bins[hours - 3];
    const isCount = measure === "admitted";
    const topic = focus === null ? hours + " hourly intervals" : bucketLabel(at, focus, true) + (focus === 0 ? " so far" : "");
    const noSource = !tracked && !rows.some(row => row.activity.length);
    const select = (n) => { setField(n); setFocus(null); setHover(null); };
    if (!rows.length)
        return null;
    if (noSource)
        return <div className={cx("no-feed")}><Info size={17}/><span>No hourly decisions were recorded for this selection. The D74 writer is not configured for the selected countries. Coverage is shown below.</span></div>;
    return <>
    <section className={cx("flow-panel")} aria-label="Hourly trends and processing bottlenecks">
      <div className={cx("trends")}>
        <div className={cx("flow-head")}><h2>Hourly write activity</h2>
          <div className={cx("micro-controls")}><label className={cx("micro")}><Filter size={13}/><select aria-label="Admission field" value={field} onChange={e => select(+e.target.value)}><option value="-1">All 4 fields</option>{feeds.map((s, i) => <option key={s} value={i}>{s}</option>)}</select><ChevronDown size={14}/></label>
          <label className={cx("micro period")}><select aria-label="Hourly window" value={hours} onChange={e => { setHours(+e.target.value); setFocus(null); setHover(null); }}>{[6, 12, 24].map(n => <option key={n} value={n}>{n}h</option>)}</select><ChevronDown size={14}/></label></div>
        </div>
        <div className={cx("flow-score")}>
          <div className={cx("total-ops")}><strong>{num(report.all.admitted)}</strong><span>course-field hours with writes</span><span className={cx("divider")}>·</span><b>{num(report.all.checks)}</b><span>checks</span></div>
          <div className={cx("scale-mode")} role="group" aria-label="Chart measure"><button aria-pressed={isCount} onClick={() => setMeasure("admitted")}>Write activity</button><button aria-pressed={!isCount} onClick={() => setMeasure("checks")}>Checks</button></div>
        </div>
        <div className={cx("chart")} aria-label={(isCount ? "Distinct course-field pairs with writes per hour" : "Writer checks") + " by hour, Melbourne time"}>
          <div className={cx("chart-grid")} aria-hidden="true">{[1, 0.5, 0].map(y => <div key={y} style={{ bottom: y * 100 + "%" }}><span>{num(ceil * y)}</span></div>)}</div>
          <div className={cx("plot")}>
          {report.bins.map((b, i) => {
            const stamp = bucketLabel(at, b.age), desc = bucketLabel(at, b.age, true) + (b.age === 0 ? " (partial)" : "") + " · " + num(b.all.admitted) + " with writes · " + num(b.all.checks) + " checks";
            const major = i % (hours / 6) === 0;
            return <button key={b.age} className={cx("bucket" + (b.age === 0 ? " partial" : "") + (focus === b.age ? " chosen" : ""))} aria-pressed={focus === b.age} aria-label={desc} title={desc} onMouseEnter={() => setHover(b.age)} onMouseLeave={() => setHover(null)} onFocus={() => setHover(b.age)} onBlur={() => setHover(null)} onClick={() => { setFocus(focus === b.age ? null : b.age); setHover(null); }}>
              <span className={cx("stack")}>{b.series.map((item, j) => item[measure] > 0 ? <span key={j} style={{ height: (100 * item[measure] / ceil) + "%", background: colours[j] }}/> : null)}{!b.all[measure] && <span className={cx("zero")}/>}</span>
              {(major || b.age === 0) && <span className={cx("tick" + (b.age === 0 ? " now" : ""))}>{stamp}</span>}
            </button>;
        })}
          </div>
        </div>
        <div className={cx("chart-under")}><div className={cx("chart-legend")}>{feeds.map((x, i) => field !== -1 && i !== field ? null : <span key={x}><i style={{ background: colours[i] }}/>{x} <b>{num((pointed || report).series[i][measure])}</b></span>)}</div>
          <div className={cx("chart-foot")} aria-live="polite">{pointed ? <span>{bucketLabel(at, pointed.age, true)}{pointed.age === 0 ? " so far" : ""} · <b>{num(pointed.all.admitted)}</b> with writes · <b>{num(pointed.all.checks)}</b> checks</span> : <span>Last full hour <b>{bucketLabel(at, 1)}</b> · <b>{num(full.all.admitted)}</b> with writes from <b>{num(full.all.checks)}</b> checks · Previous hour <b>{num(prior.all.admitted)}</b> with writes</span>}</div>
        </div>
      </div>
      <div className={cx("reasons")}>
        <div className={cx("flow-head")}><h2>Processing bottlenecks</h2><button className={cx("text-btn")} onClick={() => setShow(true)}>Details</button></div>
        <div className={cx("reason-note")}>{focus !== null ? <button className={cx("hour-active")} onClick={() => setFocus(null)}>{bucketLabel(at, focus, true)}<X size={13}/></button> : <span>{all.checks ? `Top reasons · % of ${num(all.checks)} checks` : "No recorded checks"}</span>}<span>{field < 0 ? "All 4 fields" : feeds[field]}</span></div>
        {top.length ? <div className={cx("cause-list")}>{top.map(c => <button className={cx("cause")} key={c.key} title={c.action} onClick={() => setShow(true)}><span>{c.name}</span><b>{num(all[c.key])}</b><strong>{rate(all[c.key], all.checks)}</strong><span className={cx("track")}><i style={{ width: Math.max(0.4, 100 * all[c.key] / all.checks) + "%" }}/></span></button>)}</div> : <div className={cx("quiet")}>{!all.checks ? "No checks in this interval." : "All checks led to a write."}</div>}
        <div className={cx("held")}><Timer size={15}/><span><b>{num(all.proofHeld)}</b> checks passed proof but did not write</span></div>
      </div>
    </section>
    {show && <Sheet title="Processing details" close={() => setShow(false)}>
      <div className={cx("overline")}>{topic} · {field === -1 ? "All 4 fields" : feeds[field]}</div>
      <p>{num(rows.length)} {rows.length === 1 ? "provider" : "providers"} · Melbourne time. The striped bar shows the partial hour at the time of measurement.</p>
      <div className={cx("mini-grid")}>{[["Checks", all.checks], ["Write receipts", all.writes], ["Course-field hours with writes", all.admitted]].map(([x, v]) => <div key={x}><span>{x}</span><strong>{num(+v)}</strong></div>)}</div>
      <h3>Admission activity</h3>
      <div className={cx("detail-table")}><table><thead><tr><th>Field</th><th>Checks</th><th>Receipts</th><th>Course-field hours with writes</th><th>Proof held</th></tr></thead><tbody>{series.map((a, i) => field !== -1 && field !== i ? null : <tr key={i}><th>{feeds[i]}</th><td>{num(a.checks)}</td><td>{num(a.writes)}</td><td>{num(a.admitted)}</td><td>{num(a.proofHeld)}</td></tr>)}</tbody></table></div>
      <p className={cx("meta")}>A course-field pair with a write counts once per hour. A later hour may count the same pair again. This includes corrections, refreshes and rebindings. New retained fields, extra dates, losses and newly complete courses cannot be distinguished from these aggregates and remain unknown. A change in cohort cannot be attributed to admission.</p>
      <h3>Where checks stopped</h3>
      <dl className={cx("explain reasons-dl")}>{ranked.filter(c => all[c.key]).map(c => <div key={c.key}><dt>{c.name}<small>{num(all[c.key])} · {rate(all[c.key], all.checks)}</small></dt><dd>{c.action}</dd></div>)}</dl>
      {all.checks === all.writes && <p>No unsuccessful checks in this selection.</p>}
      <p className={cx("meta")}>Each check has one primary outcome. Proof held counts D74 checks that passed proof, produced no receipt and were not already filled. This subset is included in the reasons above. Multiple attempts can involve one course.</p>
      <h3>Time to write and validate</h3>
      <dl className={cx("data-list")}>
        <div><dt>Mean proof age at write · {num(all.matched)} matched</dt><dd>{duration(all.proofLag, all.matched)}</dd></div>
        <div><dt>Mean time to first check · {num(all.validated)} matched</dt><dd>{duration(all.validateLag, all.validated)}</dd></div>
        <div><dt>First validation invalid or inconclusive</dt><dd>{num(all.failed)}</dd></div>
        <div><dt>D74 receipts awaiting first validation</dt><dd>{num(all.pending)}</dd></div>
        <div><dt>D74 write receipts / checks</dt><dd>{num(all.writes - all.bulkWrites)} / {num(all.checks - all.bulk)}</dd></div>
        <div><dt>Bulk write receipts / checks</dt><dd>{num(all.bulkWrites)} / {num(all.bulk)}</dd></div>
      </dl>
      <p className={cx("meta")}>Proof age includes time in storage before reuse. The first validation may later be superseded. A dash means no matched sample. D74 times use the recorded batch start, bulk times use the receipt time.</p>
      {rows.length > 1 && <><h3>Providers with the most checks without a write</h3><div className={cx("top-providers")}>{rows.map(r => ({ r, a: aggregateOps([r], hours, field, focus).all })).filter(x => x.a.checks > x.a.writes).sort((l, r) => r.a.checks - r.a.writes - l.a.checks + l.a.writes).slice(0, 5).map(({ r, a }) => <button key={r.provider_id} onClick={() => { setShow(false); onPick(r.provider_id); }}><span>{r.display_name.split(";")[0]}</span><b>{num(a.checks - a.writes)}</b></button>)}</div></>}
      <p className={cx("meta")}>Includes only checks linked to a course and provider in the selection. Missing course IDs and separate writing services are excluded. Description, academic entry and scholarships remain in the coverage table.</p>
      <button className={cx("btn primary")} onClick={() => saveHours(rows, hours, field, focus)}><Download size={15}/>Export hourly CSV</button>
    </Sheet>}
  </>;
}
