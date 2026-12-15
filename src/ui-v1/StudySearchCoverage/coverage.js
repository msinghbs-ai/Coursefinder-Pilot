function bad() { throw Error("Incomplete coverage response."); }
function count(v) {
    const n = typeof v === "string" && /^\d+$/.test(v) ? Number(v) : v;
    if (typeof n !== "number" || !Number.isSafeInteger(n) || n < 0)
        bad();
    return n;
}
function vector(v, len) { if (!Array.isArray(v) || v.length !== len)
    bad(); return v.map(count); }
function stringValue(v, limit = 600) { if (typeof v !== "string" || v.length > limit)
    bad(); return v; }
function bool(v) { if (typeof v !== "boolean")
    bad(); return v; }
function rowSchema(input) {
    if (!input || typeof input !== "object")
        bad();
    let r = input;
    if ((r.scope !== "international" && r.scope !== "dashboard") || (r.kind !== "university" && r.kind !== "university_college"))
        bad();
    if (!/^[0-9a-f-]{36}$/i.test(stringValue(r.provider_id)) || !Number.isFinite(Date.parse(stringValue(r.measured_at))) || !/^\d{4}-\d\d-\d\dT[\d:.]+Z$/.test(stringValue(r.measured_at)))
        bad();
    // Optional rank-6 sections are independently verified. Missing sections are unavailable, not zero.
    const hasReaders = r.readers !== undefined;
    const hasActivity = r.activity !== undefined;
    if (hasReaders && (!Array.isArray(r.readers) || r.readers.length !== 7))
        bad();
    if (hasActivity && (!Array.isArray(r.activity) || r.activity.length > 192))
        bad();
    const readers = hasReaders ? r.readers.map(x => stringValue(x, 24)) : null;
    if (readers && readers.some(s => !["Yes", "No", "Source only", "Partial", "Built, not run"].includes(s)))
        bad();
    const seen = new Set();
    const activity = (hasActivity ? r.activity : []).map(v => {
        const p = vector(v, 21);
        const key = p[0] + "/" + p[1];
        if (seen.has(key) || p[0] > 23 || p[1] > 3 || p[2] !== p[3] + p.slice(5, 12).reduce((a, b) => a + b, 0) || p[4] > p[3] || p[12] > p[2] - p[3] - p[5] || p[13] > p[2] || p[14] > Math.min(p[13], p[3]) || p[16] > p[3] || p[18] + p[20] > p[3] - p[14])
            bad();
        seen.add(key);
        return p;
    });
    const regions = Array.isArray(r.regions) ? r.regions.map(k => {
        if (!k || !/^[A-Z]{2}$/.test(stringValue(k.iso)))
            bad();
        return { iso: k.iso, name: stringValue(k.name, 160), currency: k.currency === null ? null : stringValue(k.currency, 3), tracked: bool(k.tracked) };
    }) : null;
    return {
        report_rows: count(r.report_rows), measured_at: stringValue(r.measured_at), scope: r.scope, yr: count(r.yr), country: stringValue(r.country, 2),
        regions, activity, reader_measured_at: hasReaders ? stringValue(r.reader_measured_at) : null, activity_measured_at: hasActivity ? stringValue(r.activity_measured_at) : null, provider_id: stringValue(r.provider_id), display_name: stringValue(r.display_name), cricos: stringValue(r.cricos, 80), kind: r.kind, courses: count(r.courses),
        complete: count(r.complete), priority_complete: count(r.priority_complete), filled: vector(r.filled, 7), last_gaps: vector(r.last_gaps, 7),
        core: vector(r.core, 3), core_last: vector(r.core_last, 3), cycle_copies: hasReaders ? count(r.cycle_copies) : null, fields_results: hasReaders ? count(r.fields_results) : null, matrix_signal: count(r.matrix_signal),
        matrix_last: count(r.matrix_last), readers, fee_rule: hasReaders ? bool(r.fee_rule) : null, schedules: hasReaders ? count(r.schedules) : null, intake_rule: hasReaders ? bool(r.intake_rule) : null, calendar_year: !hasReaders || r.calendar_year === null ? null : count(r.calendar_year), entry_sources: hasReaders ? count(r.entry_sources) : null
    };
}
export const fields = ["Description", "Official link", "Fees", "Intakes", "Academic entry", "English", "Scholarships"];
export const priorityFields = ["Official link", "Tuition", "Start date"];
export const sum = (arr) => arr.reduce((a, b) => a + b, 0);
export const num = (n) => n.toLocaleString("en-AU");
export function rate(n, t, d = 1) {
    if (!t)
        return "—";
    const pct = 100 * n / t;
    if (n && pct < 1 / (10 ** d))
        return "<" + (1 / 10 ** d) + "%";
    if (n < t && +pct.toFixed(d) === 100)
        return ">" + (100 - 1 / 10 ** d) + "%";
    return pct.toFixed(d) + "%";
}
export const when = (t, full = true) => new Intl.DateTimeFormat("en-AU", { timeZone: "Australia/Melbourne", ...(full ? { day: "numeric", month: "short", year: "numeric" } : {}), hour: "2-digit", minute: "2-digit", second: "2-digit", timeZoneName: "short", hourCycle: "h23" }).format(new Date(t));
export function readReport(input) {
    if (!Array.isArray(input) || input.length < 2 || input.length > 5000)
        bad();
    const rows = input.map(rowSchema);
    const registry = rows.find(r => r.regions?.length)?.regions;
    if (!registry || !registry.length || rows.some(r => !registry.some(c => c.iso === r.country)))
        bad();
    rows[0].regions = registry;
    const unique = new Set();
    for (const r of rows) {
        const key = r.scope + "-" + r.provider_id;
        const valid = (a, g, n) => a.every((v, i) => v <= r.courses && v >= n && g[i] <= r.courses - v) && sum(g) + n <= r.courses;
        if (!r.courses || r.report_rows !== rows.length || r.yr !== rows[0].yr || r.measured_at !== rows[0].measured_at || unique.has(key) ||
            (r.scope === "dashboard" && r.kind !== "university") || !valid(r.filled, r.last_gaps, r.complete) || !valid(r.core, r.core_last, r.priority_complete) ||
            r.core[0] !== r.filled[1] || r.core[1] > r.filled[2] || r.core[2] > r.filled[3] || (r.readers && (r.fields_results > r.cycle_copies || r.cycle_copies > r.courses)))
            throw Error("Inconsistent report");
        unique.add(key);
    }
    if (!rows.some(r => r.scope === "international") || !rows.some(r => r.scope === "dashboard") ||
        rows.some(r => r.scope === "international" && r.kind === "university" && !unique.has("dashboard-" + r.provider_id)))
        throw Error("Incomplete report");
    return rows;
}
export function aggregate(rows) {
    const list = (k, len) => Array.from({ length: len }, (_, i) => sum(rows.map(r => r[k][i])));
    const total = (k) => sum(rows.map(r => r[k]));
    return { courses: total("courses"), complete: total("complete"), priority_complete: total("priority_complete"), core: list("core", 3), core_last: list("core_last", 3), filled: list("filled", 7), last_gaps: list("last_gaps", 7) };
}
export function csv(rows) {
    const series = ["description", "official_link", "fees", "intakes", "academic_entry", "english", "scholarships"];
    const core = ["official_link", "tuition", "start_date"];
    const header = ["measured_utc", "scope", "year", "country", "provider_id", "provider", "provider_code", "type", "courses", "complete", "one_short", "missing_values",
        ...series.map(t => t + "_present"), ...series.map(t => t + "_last_gap"), ...series.map(t => t + "_reader"), "cycle_copies", "fields_results", "provider_matrix_signals", "provider_matrix_last_gap", "fee_rule", "fee_schedules", "intake_rule", "calendar_year", "entry_sources",
        "priority_complete", "priority_one_short", ...core.map(t => "priority_" + t + "_present"), ...core.map(t => "priority_" + t + "_last_gap"), "reader_measured_utc"];
    const item = (x) => { let s = String(x ?? ""); if (/^[\s]*[=+@-]/.test(s))
        s = "'" + s; return '"' + s.replaceAll('"', '""') + '"'; };
    return [header, ...rows.map(r => [r.measured_at, r.scope, r.yr, r.country, r.provider_id, r.display_name, r.cricos, r.kind, r.courses, r.complete, sum(r.last_gaps), 7 * r.courses - sum(r.filled), ...r.filled, ...r.last_gaps, ...(r.readers || series.map(() => "")), r.cycle_copies, r.fields_results, r.matrix_signal, r.matrix_last, r.fee_rule, r.schedules, r.intake_rule, r.calendar_year, r.entry_sources, r.priority_complete, sum(r.core_last), ...r.core, ...r.core_last, r.reader_measured_at])].map(r => r.map(item).join(",")).join("\r\n");
}
