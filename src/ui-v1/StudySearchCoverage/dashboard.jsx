import React from 'react'
import { cx } from './styles.js';
import { useEffect, useRef, useState } from "react";
import { BookOpen, Building2, Search, ArrowDownUp, ChevronDown, ChevronUp, RefreshCw, Download, Clock3, Globe2, GraduationCap, X, Layers, ClipboardCheck, BarChart3, CheckCircle2, TriangleAlert, CircleHelp, Settings2 } from "lucide-react";
import { aggregate, csv, num, priorityFields, rate, sum, when } from "./coverage.js";
import { Activity } from "./activity.jsx";
import { Details, Help, Sheet } from "./panels.jsx";
import { WhyStrip } from "./why.jsx";
import { ClaimLine } from "./claims.jsx";
import { MissingReaders } from "./readers.jsx";
import { CourseList, GapNumber } from "./courseList.jsx";
import { fieldKey, shownNumber } from "./courses.js";
import { FIRST_REASON, notRecorded, totalReasons, whyFor, whyTitle } from "./reasons.js";
const modes = ["Coverage", "Filled", "Missing", "Why missing", "One short", "Readers"];
const fieldLabels = ["Description", "Official link", "Fees", "Intakes", "Academic entry", "English", "Scholarships"];
const clean = (s) => s;  // names are shown as the register holds them
const getValues = (r, core) => core ? r.core : r.filled;
const getLast = (r, core) => core ? r.core_last : r.last_gaps;
const getFull = (r, core) => core ? r.priority_complete : r.complete;
const shade = (a, n) => !n ? "" : a === n ? "deep" : a / n >= 0.8 ? "high" : a / n >= 0.6 ? "good" : a / n >= 0.4 ? "mid" : a / n >= 0.2 ? "low" : "tiny";
function score(r, k, m, core, why) {
    if (k === "courses")
        return r.courses;
    if (k === "complete")
        return getFull(r, core);
    if (k === "short")
        return sum(getLast(r, core));
    if (typeof k !== "number")
        return 0;
    const a = getValues(r, core)[k];
    if (m === "Why missing")
        return why ? why[k] : 0;
    if (m === "Missing")
        return r.courses - a;
    if (m === "One short")
        return getLast(r, core)[k];
    if (m === "Coverage")
        return r.courses ? a / r.courses : 0;
    if (m === "Readers" && "readers" in r)
        return ["No", "Built, not run", "Source only", "Partial", "Yes"].indexOf(r.readers[k]);
    return a;
}
function download(rows, reasons) {
    const href = URL.createObjectURL(new Blob(["\uFEFF" + csv(rows, reasons)], { type: "text/csv;charset=utf-8" }));
    const a = document.createElement("a");
    a.href = href;
    a.download = "StudySearch-" + rows[0].scope + "-" + rows[0].yr + "-" + rows[0].measured_at.replace(/[^0-9]/g, "").slice(0, 14) + "Z.csv";
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(href), 2000);
}
function Ring({ n, total }) {
    const p = total ? n / total : 0;
    return <div className={cx("ring")} aria-label={rate(n, total) + " of courses"}><svg viewBox="0 0 76 76" aria-hidden="true"><circle cx="38" cy="38" r="34" fill="none" stroke="currentColor" opacity=".17" strokeWidth="6"/><circle cx="38" cy="38" r="34" fill="none" stroke="currentColor" strokeLinecap={n ? "round" : "butt"} strokeWidth="6" pathLength="100" strokeDasharray={p * 100 + " 100"} transform="rotate(-90 38 38)"/></svg><b>{rate(n, total)}</b></div>;
}
function Delta({ change }) {
    if (change === undefined)
        return null;
    return <span title="Change since the previous refresh" className={cx("delta " + (change > 0 ? "up" : change < 0 ? "down" : ""))}>{change > 0 ? "+" : ""}{num(change)}</span>;
}
function Legend({ mode }) {
    if (mode === "Readers")
        return <span className={cx("legend")}>Reader configuration by provider</span>;
    if (mode === "One short")
        return <span className={cx("legend")}>Courses missing only the named field</span>;
    if (mode === "Why missing")
        return <span className={cx("legend")}>Missing values under the reason you choose</span>;
    if (mode === "Missing")
        return <span className={cx("legend")}>Courses missing each field</span>;
    return <span className={cx("legend")}>0%<span aria-label="Coverage colour scale" className={cx("swatches")}>{["tiny", "low", "mid", "good", "high", "deep"].map(c => <i className={cx(c)} key={c}/>)}</span>100%</span>;
}
export default function Dashboard({ app }) {
    const { rows, previous, busy, ready, status, panel, show, warning, setWarning, success, refresh, why, readWhy } = app;
    const [reason, setReason] = useState(FIRST_REASON);
    const reasons = why.state === "ready" ? why.reasons : null;
    const [scope, setScope] = useState("international"), [core, setCore] = useState(false), [mode, setMode] = useState("Coverage");
    const [country, setCountry] = useState(""), [provider, setProvider] = useState("");
    const [query, setQuery] = useState(""), [key, setKey] = useState("courses"), [asc, setAsc] = useState(false), [selected, setSelected] = useState("");
    const scroll = useRef(null);
    // UI-CoverageToCourses (release 670): the number whose courses are open
    const [pick, setPick] = useState(null);
    const openCourses = (row, i, count, why = null, three = false) => { setPick({ scope, providers: row ? [row.provider_id] : results.length === rows.filter(r => r.scope === scope).length ? null : results.map(r => r.provider_id), field: fieldKey(i, three), count, reason: why, title: row ? row.display_name : results.length === 1 ? results[0].display_name : num(results.length) + " providers" }); show("courses"); };
    const year = rows[0].yr, measured = rows[0].measured_at;
    const regions = rows[0].regions || [];
    const place = regions.find(r => r.iso === country);
    const providers = rows.filter(r => r.scope === scope && (!country || r.country === country)).sort((a, b) => a.display_name.localeCompare(b.display_name, "en"));
    const cohort = providers.filter(r => !provider || r.provider_id === provider), total = aggregate(cohort);
    // CF-247 s2146: archived courses are not in the totals; their count is shown beside the Courses total
    const archivedCount = cohort.reduce((n, r) => n + (Number(app.archived?.[r.provider_id]) || 0), 0);
    const tracked = regions.some(r => r.tracked && cohort.some(x => x.country === r.iso));
    const prev = previous ? aggregate(previous.filter(r => r.scope === scope && (!country || r.country === country) && (!provider || r.provider_id === provider))) : null;
    const changeProvider = (value) => { setProvider(value); setQuery(""); };
    const [resetKey, setResetKey] = useState(0);
    const reset = () => { setResetKey(v => v + 1); setCountry(""); setScope("international"); changeProvider(""); setView(false, "Coverage", "courses"); };
    const selectedProvider = providers.find(r => r.provider_id === provider);
    const excludedRegions = regions.filter(r => !r.tracked && cohort.some(c => c.country === r.iso)).map(r => r.name);
    const codeLabel = "provider code";
    const currency = place?.currency || "the local currency";
    const results = cohort.filter(r => (r.display_name + " " + r.cricos).toLowerCase().includes(query.trim().toLowerCase()));
    const totals = aggregate(results), sorted = [...results].sort((a, b) => {
        const z = key === "name" ? a.display_name.localeCompare(b.display_name, "en") : score(a, key, mode, core, whyFor(reasons, a)?.[reason]) - score(b, key, mode, core, whyFor(reasons, b)?.[reason]);
        return (asc ? z : -z) || a.display_name.localeCompare(b.display_name, "en");
    });
    const selectedRow = cohort.find(r => r.provider_id === selected);
    const headers = core ? priorityFields : fieldLabels;
    const short = sum(total.last_gaps);
    const open = (r) => { setSelected(r.provider_id); show("provider"); };
    const whyTotals = reasons ? totalReasons(reasons, results) : null;
    // read when it is asked for, and again after a refresh while it is on the screen
    const wanted = mode === "Why missing" || panel === "provider" || (panel === "courses" && Boolean(pick?.reason));
    useEffect(() => { if (wanted) readWhy(); }, [wanted, readWhy]);
    function setView(c, m, sort) {
        setCore(c);
        setMode(m);
        if (sort !== undefined) {
            setKey(sort);
            setAsc(false);
        }
        else if (c !== core || typeof key === "number") {
            setKey("courses");
            setAsc(false);
        }
    }
    useEffect(() => { if (scroll.current) {
        scroll.current.scrollTop = 0;
        scroll.current.scrollLeft = 0;
    } }, [scope, mode, query, core, provider, country]);
    function heading(k, label) {
        const active = key === k;
        const Icon = active ? (asc ? ChevronUp : ChevronDown) : ArrowDownUp;
        return <th scope="col" key={String(k)} aria-sort={active ? (asc ? "ascending" : "descending") : "none"} className={cx(active ? "sort-active" : "")}><button title={"Sort by " + label} onClick={() => { setKey(k); setAsc(active ? !asc : k === "name"); if (scroll.current)
            scroll.current.scrollTop = 0; }}>{label}<Icon size={13} strokeWidth={active ? 2.4 : 1.8}/></button></th>;
    }
    function cell(r, i, summary = false) {
        const a = getValues(r, core)[i], q = getLast(r, core)[i], n = r.courses;
        let label = rate(a, n, summary ? 1 : 0), tone = shade(a, n);
        if (mode === "Readers") {
            if (summary) {
                label = results.filter(v => v.readers[i] === "Yes").length + " / " + results.length;
                tone = "neutral";
            }
            else {
                label = r.readers[i];
                tone = label === "Yes" ? "high" : label === "No" ? "tiny" : label === "Partial" ? "low" : "neutral";
            }
        }
        else if (mode === "Filled")
            label = num(a);
        else if (mode === "Missing" || mode === "One short") {
            const v = mode === "Missing" ? n - a : q;
            label = num(v);
            tone = v ? (mode === "One short" ? "last" : "gap") : "empty";
        }
        if (mode === "Why missing") {
            const w = summary ? whyTotals : whyFor(reasons, r);
            const v = w && !notRecorded(reasons, reason, i) ? w[reason][i] : null, tip = w ? whyTitle(headers[i], w, i, num, reasons) : headers[i] + " · " + num(n - a) + " missing";
            return <td key={i}><div className={cx("heat " + (v ? "gap" : "empty"))} title={tip} role="group" aria-label={tip}>{v === null ? "—" : <GapNumber n={v} open={() => openCourses(summary ? null : r, i, "missing", reason)}/>}</div></td>;
        }
        const gap = mode === "Missing" || mode === "One short";
        const title = mode === "Readers" ? (summary ? "Providers marked Yes" : headers[i] + " reader · " + label) : headers[i] + " · " + num(a) + " of " + num(n) + " courses · " + num(n - a) + " missing · " + num(q) + " one short";
        return <td key={i}><div className={cx("heat " + tone)} title={title} role={gap ? "group" : undefined} aria-label={title}>{gap ? <GapNumber n={mode === "Missing" ? n - a : q} open={() => openCourses(summary ? null : r, i, (core ? "priority_" : "") + (mode === "Missing" ? "missing" : "one_short"), null, core)}/> : label}</div></td>;
    }
    function tableRow(r, all = false) {
        const f = getFull(r, core), one = sum(getLast(r, core));
        const item = r;
        return <tr key={all ? "aggregate" : item.provider_id} className={cx(all ? "aggregate" : "item")} onClick={all ? undefined : () => open(item)}>
      <th scope="row">{all ? <span className={cx("all-title")}><Layers size={16}/>{results.length === cohort.length ? (provider ? "Selected" : "All providers") : "Filtered total"}<span>{num(results.length)}</span></span> :
                <button type="button" className={cx("provider")} title={item.display_name + " · " + item.country + " " + item.cricos} onClick={e => { e.stopPropagation(); open(item); }}><span>{clean(item.display_name)}</span><span className={cx("sr")}> · View provider details</span></button>}{!all && <ClaimLine claims={app.claims} provider={item.provider_id}/>}</th>
      <td className={cx("number")}>{num(r.courses)}</td>
      {headers.map((_, i) => cell(r, i, all))}
      <td className={cx("number bold")} title={rate(f, r.courses) + " complete"}>{num(f)}</td><td className={cx("number short")}>{num(one)}</td>
    </tr>;
    }
    const isIntl = scope === "international";
    return <>
    <div className={cx("wrap")}>
      <div className={cx("heading")}><div><div className={cx("title-line")}><h1>Course coverage</h1><span className={cx("year")}>{year}</span></div>
        <div className={cx("measured")} title={app.measurement} aria-live="polite"><Clock3 size={15}/><span>{status}</span><span className={cx("sep")}>·</span><time dateTime={measured}>{when(measured)}</time></div></div>
        <div className={cx("actions")}><button onClick={() => show("help")} className={cx("plain")} aria-label="Definitions"><BookOpen size={17}/><span>Definitions</span></button><button className={cx("btn")} disabled={!sorted.length} onClick={() => download(sorted, mode === "Why missing" ? reasons : null)}><Download size={16}/>Export CSV</button><button className={cx("btn primary")} disabled={!ready || !!busy} onClick={() => refresh()} title="Refresh all three report sections"><RefreshCw size={16} className={cx(busy === "Refreshing" ? "spin" : "")}/>{busy || "Refresh"}</button></div>
      </div>
      {warning && <div className={cx("notice alert")} role="alert"><TriangleAlert size={17}/><span>{warning}</span><button className={cx("icon")} aria-label="Dismiss" onClick={() => setWarning("")}><X size={17}/></button></div>}
      {success && <div className={cx("toast")} role="status"><CheckCircle2 size={17}/>{success}</div>}
      <section className={cx("filter-strip")} aria-label="Dashboard filters">
        <label className={cx("global-filter")}><span className={cx("filter-name")}><Globe2 size={15}/>Country</span><span className={cx("filter-select")}><select aria-label="Country" value={country} onChange={e => { setCountry(e.target.value); changeProvider(""); }}><option value="">All countries</option>{regions.map(r => <option value={r.iso} key={r.iso}>{r.name}</option>)}</select><ChevronDown size={15}/></span></label>
        <label className={cx("global-filter")}><span className={cx("filter-name")}><Building2 size={15}/>Provider</span><span className={cx("filter-select")}><select aria-label="Provider" title={selectedProvider?.display_name || "All providers"} value={provider} onChange={e => changeProvider(e.target.value)} disabled={!providers.length}><option value="">{providers.length ? "All providers (" + providers.length + ")" : "No matching providers"}</option>{providers.map(r => <option key={r.provider_id} value={r.provider_id}>{clean(r.display_name)} · {country ? "" : r.country + " "}{r.cricos}</option>)}</select><ChevronDown size={15}/></span></label>
        <label className={cx("global-filter")}><span className={cx("filter-name")}><GraduationCap size={16}/>Courses</span><span className={cx("filter-select")}><select aria-label="Course population" value={scope} onChange={e => { setScope(e.target.value); changeProvider(""); }}><option value="international">International courses</option><option value="dashboard">All university courses</option></select><ChevronDown size={15}/></span></label>
        <button className={cx("reset")} onClick={reset} title="Reset all dashboard filters">Reset</button>
      </section>
      {!cohort.length ? <div className={cx("panel empty-country")}><Building2 size={27}/><h2>{provider ? "This provider has no matching courses" : "No qualifying courses" + (place ? " in " + place.name : "")}</h2><p>No active {isIntl ? "university or university college courses open to international students" : "university courses"} were returned for this selection.</p><button className={cx("btn")} onClick={reset}>Reset filters</button></div> : <>
      <section className={cx("summary")} aria-label="All courses in selected population">
        <div className={cx("metric")}><div><div className={cx("metric-l")}>Courses</div><strong>{num(total.courses)}<Delta change={prev ? total.courses - prev.courses : undefined}/></strong><small>Across {cohort.length} {cohort.length === 1 ? "provider" : "providers"}{archivedCount > 0 && <span data-archived-beside> · {num(archivedCount)} archived, not counted</span>}</small></div><div className={cx("symbol")}><GraduationCap size={25} strokeWidth={1.7}/></div></div>
        <button className={cx("metric feature")} onClick={() => setView(false, "Coverage", "complete")} title="Rank providers by completed courses"><div><div className={cx("metric-l")}>All seven fields</div><strong>{num(total.complete)}<Delta change={prev ? total.complete - prev.complete : undefined}/></strong><small>{num(total.courses - total.complete)} incomplete</small></div><Ring n={total.complete} total={total.courses}/></button>
        <button className={cx("metric")} onClick={() => setView(false, "One short", "short")} title="See the last missing field"><div><div className={cx("metric-l")}>One short</div><strong>{num(short)}<Delta change={prev ? short - sum(prev.last_gaps) : undefined}/></strong><small>6 of 7 fields present</small></div><div className={cx("symbol amber")}><BarChart3 size={24}/></div></button>
        <button className={cx("metric priority")} onClick={() => setView(true, "Coverage", "complete")} title="See the three priority checks"><div><div className={cx("metric-l")}>Priority fields</div><strong>{num(total.priority_complete)}<Delta change={prev ? total.priority_complete - prev.priority_complete : undefined}/></strong><small>Link, tuition &amp; start date</small></div><Ring n={total.priority_complete} total={total.courses}/></button>
      </section>
      {tracked && excludedRegions.length > 0 && <div className={cx("no-feed")}><CircleHelp size={17}/><span>The D74 writer is not configured for {excludedRegions.join(", ")}. Coverage includes these countries. The chart counts available logs only.</span></div>}
      {app.operational ? <Activity key={[country, provider, scope, resetKey].join("-")} at={app.times[2]} tracked={tracked} rows={cohort.map(r => ({ ...r, measured_at: app.times[2] }))} onPick={changeProvider}/> : null}
      <section className={cx("panel")} aria-labelledby="providers">
        <div className={cx("panel-top")}>
          <div className={cx("panel-title")}><h2 id="providers">{provider ? clean(selectedProvider?.display_name || "Provider") : "Provider coverage"}</h2><button className={cx("icon hint")} aria-label="How coverage is calculated" onClick={() => show("help")}><CircleHelp size={16}/></button></div>
          <div className={cx("toolbar")}>
            <label className={cx("search")}><Search size={17}/><input aria-label={"Search provider or " + codeLabel} placeholder={"Search provider or " + codeLabel} value={query} onChange={e => setQuery(e.target.value)}/>{query && <button className={cx("icon")} aria-label="Clear search" onClick={() => setQuery("")}><X size={16}/></button>}</label>
          </div>
        </div>
        <div className={cx("controls")}>
          <div className={cx("seg")} role="group" aria-label="Cell values">{modes.filter(m => (!core || (m !== "Readers" && m !== "Why missing")) && (m !== "Readers" || app.operational)).map(m => <button key={m} aria-pressed={mode === m} onClick={() => setView(core, m, m === "One short" ? "short" : undefined)}>{m}</button>)}</div>
          <Legend mode={mode}/>
          <label className={cx("select field-select")}><Settings2 size={16}/><select aria-label="Field group" value={core ? "three" : "seven"} onChange={e => setView(e.target.value === "three", mode === "Readers" || mode === "Why missing" ? "Coverage" : mode, "courses")}><option value="seven">All 7 fields</option><option value="three">Priority 3</option></select><ChevronDown size={15}/></label>
        </div>
        {mode === "Why missing" && <WhyStrip why={why} headers={headers} totals={whyTotals} reason={reason} setReason={setReason} retry={app.retryWhy} refresh={refresh}/>}
        {core && <div className={cx("priority-info")}><ClipboardCheck size={17}/><span>Priority checks require an official link, evidence of international tuition in {currency} and a dated intake in {year}. <b>{num(sum(totals.core_last))}</b> courses in this table need one more.</span><button className={cx("text-btn")} onClick={() => setView(false, "Coverage", "courses")}>All 7 fields</button></div>}
        <div className={cx("table-box")} ref={scroll} role="region" aria-label="Provider field table" tabIndex={0}>
          <table className={cx(core ? "core" : "")}><caption className={cx("sr")}>{isIntl ? "Courses open to international students at universities and university colleges" : "All active university courses"} · {mode} · {year}</caption>
            <colgroup><col className={cx("name-col")}/><col className={cx("course-col")}/>{headers.map(x => <col key={x} className={cx("field-col")}/>)}<col className={cx("end-col")}/><col className={cx("end-col")}/></colgroup>
            <thead><tr>{heading("name", "Provider")}{heading("courses", "Courses")}{headers.map((h, i) => heading(i, h))}{heading("complete", core ? "All 3" : "All 7")}{heading("short", "One short")}</tr></thead>
            <tbody>{!!sorted.length && tableRow(totals, true)}{sorted.map(r => tableRow(r))}</tbody>
          </table>
          {!sorted.length && <div className={cx("empty-state")}><Search size={24}/><strong>No matching providers</strong><button className={cx("text-btn")} onClick={() => setQuery("")}>Clear search</button></div>}
        </div>
        <div className={cx("foot")}><span aria-live="polite">{results.length} of {cohort.length} providers · {num(totals.courses)} courses</span><span>{isIntl ? "Universities and university colleges open to international students" : "All active courses at universities only"}</span></div>
      </section>
      <div className={cx("tail")}><span>{app.measurement}</span><button className={cx("text-btn")} onClick={() => show("help")}>View definitions</button></div>
      </>}
      {app.readers && <MissingReaders country={country} provider={provider} regions={regions}/>}
    </div>
    {panel && <Sheet title={panel === "help" ? "Coverage definitions" : panel === "courses" ? "Courses behind this number" : "Provider details"} close={() => show(null)}>
      {panel === "provider" && selectedRow ? <Details row={selectedRow} open={(i, count, why, three) => openCourses(selectedRow, i, count, why, three)} why={why} claims={app.claims} archived={Number(app.archived?.[selectedRow.provider_id]) || 0} previous={previous?.find(r => r.scope === scope && r.provider_id === selectedRow.provider_id)}/> : panel === "help" ? <Help year={year}/> : panel === "courses" && pick ? <CourseList key={pick.title + pick.field + pick.count} pick={pick} setPick={setPick} title={pick.title} fieldLabel={fieldLabels[["description", "official_link", "fees", "intakes", "entry", "english", "scholarships"].indexOf(pick.field)]} year={year} shown={shownNumber(pick, rows, reasons)} refresh={refresh} refreshing={Boolean(busy)}/> : null}
    </Sheet>}
  </>;
}
