// Compact fixed tuple returned by the hourly SQL. Each course has a single provider
// and audience flag. Identical hour/field tuples for distinct audiences add safely.
export const slots = ["age", "field", "checks", "writes", "admitted", "repeat", "binding", "calendar", "evidence", "english", "conflict", "other", "proofHeld", "bulk", "bulkWrites", "proofLag", "matched", "validateLag", "validated", "failed", "pending"];
export const feeds = ["Official link", "Fees", "Intakes", "English"];
export const colours = ["var(--ssc-colour-142)", "var(--ssc-colour-143)", "var(--ssc-colour-144)", "var(--ssc-colour-145)"];
export const causes = [
    { key: "repeat", name: "Already filled or unchanged", action: "Count existing values separately from fresh gaps. Review repeat checks and unchanged bulk submissions." },
    { key: "binding", name: "Course or link unconfirmed", action: "Check the official page, course code and international audience before matching the evidence." },
    { key: "evidence", name: "Insufficient evidence", action: "Check the year, amount, fee basis and evidence quoted by the reader." },
    { key: "english", name: "English requirements incomplete", action: "Inspect missing test components, minimum scores and linked English evidence." },
    { key: "calendar", name: "Intake date or calendar missing", action: "Check calendar approval, session and course applicability for the reporting year." },
    { key: "conflict", name: "Conflicting or duplicate values", action: "Compare the stored value, key and evidence with the incoming record. Check whether a correction is needed." },
    { key: "other", name: "Other decisions", action: "Review the remaining writer reasons before assigning a cause." },
];
export function empty() { return Object.fromEntries(slots.map(k => [k, 0])); }
export function add(a, b) { for (const k of slots.slice(2))
    a[k] += b[k]; return a; }
export const total = (items) => items.reduce(add, empty());
export function timeline(rows, hours, filter) {
    const buckets = Array.from({ length: hours }, (_, i) => ({ age: hours - 1 - i, series: feeds.map(() => empty()) }));
    for (const r of rows)
        for (const p of r.activity) {
            const [age, f] = p;
            if (age >= hours || (filter !== -1 && filter !== f))
                continue;
            const dst = buckets[hours - 1 - age].series[f];
            for (let j = 2; j < slots.length; j++)
                dst[slots[j]] += p[j];
        }
    return buckets.map(b => ({ ...b, all: total(b.series) }));
}
export function aggregateOps(rows, hours, filter, age) {
    // The international and dashboard populations overlap. Only a selected scope is additive.
    if (new Set(rows.map(r => r.scope)).size > 1)
        throw Error("Select one course population for hourly activity");
    const bins = timeline(rows, hours, filter).filter(b => age === null || b.age === age);
    const series = feeds.map((_, i) => total(bins.map(b => b.series[i])));
    return { bins, series, all: total(series) };
}
export const bucketTime = (at, age) => new Date((Math.floor(Date.parse(at) / 3600000) - age) * 3600000);
const hourFormat = new Intl.DateTimeFormat("en-AU", { timeZone: "Australia/Melbourne", hourCycle: "h23", hour: "2-digit", minute: "2-digit" });
const longFormat = new Intl.DateTimeFormat("en-AU", { timeZone: "Australia/Melbourne", day: "numeric", month: "short", hourCycle: "h23", hour: "2-digit", minute: "2-digit", timeZoneName: "short" });
export const bucketLabel = (at, age, long = false) => (long ? longFormat : hourFormat).format(bucketTime(at, age));
export function duration(seconds, n) {
    if (!n)
        return "—";
    const s = Math.round(seconds / n);
    return s < 60 ? s + "s" : s < 3600 ? Math.floor(s / 60) + "m " + s % 60 + "s" : Math.floor(s / 3600) + "h " + Math.floor(s % 3600 / 60) + "m";
}
export function hourlyCsv(rows, hours, filter, age) {
    const head = ["measured_utc", "hour_start_utc", "hour_melbourne", "partial", "scope", "country", "provider", "field", "checks", "write_receipts", "distinct_hourly_course_fields", "unchanged_or_filled", "binding", "calendar", "evidence", "english_rule", "conflict", "other", "proved_but_held", "bulk_checks", "bulk_writes", "proof_age_sum_seconds", "proof_sample", "first_validation_sum_seconds", "validation_sample", "first_invalid_or_unverifiable", "first_validation_pending", "provider_id", "report_year", "hour_end_utc", "retained_gain_status"];
    if (rows.some(row => !row.activity_measured_at))
        throw Error("Hourly activity unavailable for this snapshot");
    const lines = [head];
    for (const row of rows) {
        for (const b of timeline([row], hours, filter)) {
            if (age !== null && age !== b.age)
                continue;
            b.series.forEach((o, i) => {
                if (filter !== -1 && filter !== i)
                    return;
                lines.push([row.activity_measured_at, bucketTime(row.activity_measured_at, b.age).toISOString(), bucketLabel(row.activity_measured_at, b.age, true), String(b.age === 0), row.scope, row.country, row.display_name, feeds[i], ...slots.slice(2).map(k => String(o[k])), row.provider_id, String(row.yr), new Date(bucketTime(row.activity_measured_at, b.age).getTime() + 3600000).toISOString(), "unknown: aggregate write activity only"]);
            });
        }
    }
    return lines.map(line => line.map(s => '"' + (/^[\s]*[=+@-]/.test(s) ? "'" : "") + s.replaceAll('"', '""') + '"').join(",")).join("\r\n");
}
