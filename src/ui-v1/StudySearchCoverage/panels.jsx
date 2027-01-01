import React from 'react'
import { cx } from './styles.js';
import { useEffect, useRef } from "react";
import { X, Download } from "lucide-react";
import { fields, priorityFields, num, rate, sum, when } from "./coverage.js";
import { GapNumber } from "./courseList.jsx";
import { WhyTable } from "./why.jsx";
import { ClaimList } from "./claims.jsx";
import { REASONS } from "./reasons.js";
const source = "https://github.com/msinghbs-ai/coursefinder-admin/blob/main/docs/platform/globaled-pim/v7.2/coord-s1/2026-12-13/";
export function Sheet({ title, children, close }) {
    const dialog = useRef(null);
    useEffect(() => { const el = dialog.current; el.showModal(); const prev = document.body.style.overflow; document.body.style.overflow = "hidden"; return () => { document.body.style.overflow = prev; el.close(); }; }, []);
    return <dialog className={cx("sheet")} ref={dialog} onCancel={e => { e.preventDefault(); close(); }} onClick={e => { if (e.target === dialog.current)
        close(); }} aria-labelledby="panel-name">
    <div className={cx("sheet-inside")}><div className={cx("sheet-top")}><h2 id="panel-name">{title}</h2><button className={cx("icon")} onClick={close} aria-label="Close"><X size={20}/></button></div>
      <div className={cx("sheet-body")}>{children}</div></div>
  </dialog>;
}
export function Details({ row: r, previous, archived = 0, why = { state: "idle" }, claims = null, open }) {
    const change = (n) => n > 0 ? "+" + num(n) : num(n);
    return <>
    <h3 className={cx("provider-title")}>{r.display_name}</h3>
    <div className={cx("meta")}>{r.country} · Provider code {r.cricos} · {r.kind === "university" ? "University" : "University college"} · {r.yr}</div>
    <p>{r.scope === "international" ? "Open to international students" : "All active courses"} · {num(r.courses)} courses{archived > 0 && <span data-archived-beside> · {num(archived)} archived, not counted</span>}</p>
    <div className={cx("mini-grid")}>{[["All seven", r.complete], ["One short", sum(r.last_gaps)], ["Priority three", r.priority_complete]].map(([title, n]) => <div key={title}><span>{title}</span><strong>{num(+n)}</strong><small>{rate(+n, r.courses)}</small></div>)}</div>
    <ClaimList claims={claims} provider={r.provider_id}/>
    <h3>Seven-field coverage</h3>
    <div className={cx("detail-table")}><table><thead><tr><th>Field</th><th>Filled</th><th>Missing</th><th>One short</th>{r.readers && <th>Reader</th>}</tr></thead><tbody>{fields.map((f, i) => <tr key={f}><th>{f}<small>{rate(r.filled[i], r.courses)}</small></th>
      <td>{num(r.filled[i])}{previous && r.filled[i] !== previous.filled[i] && <small>{change(r.filled[i] - previous.filled[i])}</small>}</td><td><GapNumber n={r.courses - r.filled[i]} open={open && (() => open(i, "missing"))}/></td><td><GapNumber n={r.last_gaps[i]} open={open && (() => open(i, "one_short"))}/></td>{r.readers && <td><span className={cx("tag " + (r.readers[i] === "Yes" ? "high" : r.readers[i] === "No" ? "tiny" : "low"))}>{r.readers[i]}</span></td>}</tr>)}</tbody></table></div>
    {previous && <p className={cx("meta")}>Changes in filled counts since {when(previous.measured_at)} are shown below the total.</p>}
    <h3>Why values are missing</h3>
    <WhyTable why={why} row={r} open={open}/>
    <h3>Priority checks</h3>
    <div className={cx("detail-table")}><table><thead><tr><th>Field</th><th>Filled</th><th>Missing</th><th>One short</th></tr></thead><tbody>{priorityFields.map((f, i) => <tr key={f}><th>{f}</th><td>{num(r.core[i])}</td><td><GapNumber n={r.courses - r.core[i]} open={open && (() => open(i, "priority_missing", null, true))}/></td><td><GapNumber n={r.core_last[i]} open={open && (() => open(i, "priority_one_short", null, true))}/></td></tr>)}</tbody></table></div>
    {r.readers && <>
    <h3>Sources and reader activity</h3>
    <dl className={cx("data-list")}>{[["Stored course pages", num(r.cycle_copies)], ["Pages with field results", num(r.fields_results)], ["Fee rule", r.fee_rule ? "Active" : "None active"], ["Fee schedules", num(r.schedules)], ["Intake rule", r.intake_rule ? "Active" : "None active"], ["Last approved calendar", r.calendar_year || "None"], ["Academic entry sources", num(r.entry_sources)], ["Missing entry with provider outcome", num(r.matrix_signal)], ["Of these, only entry missing", num(r.matrix_last)]].map(([k, v]) => <div key={k}><dt>{k}</dt><dd>{v}</dd></div>)}</dl>
    <p className={cx("meta")}>A provider-level entry outcome can exist without a course-level entry row. Reader activity does not confirm publication.</p>
    </>}
    <button className={cx("btn")} onClick={() => downloadRow(r)}><Download size={16}/>Export this provider</button>
  </>;
}
import { csv } from "./coverage.js";
function downloadRow(row) {
    const a = document.createElement("a");
    const url = URL.createObjectURL(new Blob(["\uFEFF" + csv([row])], { type: "text/csv;charset=utf-8" }));
    a.href = url;
    a.download = "StudySearch-" + row.cricos + "-" + row.yr + ".csv";
    a.click();
    setTimeout(() => URL.revokeObjectURL(url), 1500);
}
export function Help({ year }) {
    const notes = ["Course description contains text.", "An active, current official course URL for international students or all audiences.", "An active fee row for " + year + ".", "An active " + year + " intake with a start date.", "An active course-level academic entry requirement.", "An active course-level English requirement.", "The course is flagged for scholarships in search. This does not guarantee an award."];
    return <>
    <h3>Which courses are included?</h3>
    <p><b>International courses</b> includes active university and university college courses open to international students.</p>
    <p><b>All university courses</b> includes every active university course, regardless of audience. University colleges are excluded.</p>
    <p>These groups overlap. Country, provider and course filters update the cards, chart and table together. Search narrows only the table and its CSV export.</p>
    <h3>Seven fields</h3><dl className={cx("explain")}>{fields.map((x, i) => <div key={x}><dt>{x}</dt><dd>{notes[i]}</dd></div>)}</dl>
    <h3>Who is working a university</h3><p>Under each provider's name: the lane that has claimed it, the field and since when, in Melbourne time. <b>Nobody</b> means there is no open claim. If the claims cannot be read, nothing is shown there.</p>
    <h3>Missing readers</h3><p>For Curators and above, below the provider table: which field no reader can read yet, at which institution, why, and what comes next. Choose <b>Show the list</b>, then a cell.</p>
    <h3>Why values are missing</h3><p>Every missing or one-short number opens the list of its courses. From there a course opens at the empty field, where a Curator or above adds the value; the course then leaves the list.</p><p>Choose <b>Why missing</b> to see every missing value under one recorded reason. The four reasons add up to the missing total.</p>
    <dl className={cx("explain")}>{REASONS.map(x => <div key={x.key}><dt>{x.label}</dt><dd>{x.meaning}</dd></div>)}</dl>
    <p><b>Not published</b> can be wrong: it means the value was not found on the page as stored. <b>Check again</b> counts the ones where a newer copy of the page is stored than the one that was checked. A dash means the platform does not record this for the field yet, so its missing values are under Not found yet.</p>
    <h3>Priority fields</h3><p>All three must be present on the same course. The link rule is unchanged. Tuition needs an active, positive international provider fee in the country’s default currency for {year}, with a basis and evidence. An intake needs evidence and a start date within {year}.</p>
    <h3>Hourly activity</h3>
    <p>The chart groups recorded link, fee, intake and English writes by Melbourne hour. Each course and field counts once per hour, including corrections. Checks include D74 and bulk attempts matched to an active course at the provider. Select a bar to inspect its bottlenecks or open Details for validation delays and an hourly export.</p>
    <p>Changing the chart field or time range affects only the chart and processing details. The table shows the current coverage snapshot. A country with no qualifying courses has no coverage percentage.</p>
    <h3>Reading the table</h3>
    <p><b>Coverage</b> divides the course count with the field by all courses in that row. Totals use course counts, so larger providers carry more weight. Open a provider to see exact counts.</p>
    <p><b>One short</b> counts courses missing exactly one field in the active set. The column identifies the last gap. <b>All 7</b> and <b>All 3</b> count complete courses.</p>
    <p><b>Readers</b> shows rule, source or activity indicators. Yes means the query found its expected signal, Partial means the configuration is incomplete or unconfirmed, and No means no qualifying signal. Source only indicates entry sources without a qualified mapping. Built, not run means no qualifying description admission was recorded. The total counts providers marked Yes.</p>
    <p>When a refresh succeeds, small signed figures beside the cards show the change since the previous measurement. All measurement times use Melbourne time.</p>
    <div className={cx("links")}><a href={source + "SEVEN-FIELD-DASHBOARD.sql"} target="_blank" rel="noreferrer">GitHub · Seven-field query</a><a href={source + "OD3-ONE-FIELD-COHORTS.sql"} target="_blank" rel="noreferrer">GitHub · Priority checks</a></div>
  </>;
}
