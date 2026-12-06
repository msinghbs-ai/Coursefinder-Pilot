// A Firecrawl acknowledgement covers a complete signed delivery. A service error
// leaves that delivery retryable; persisted items are deduplicated by the database.
export async function recordDelivery(items: unknown[], record: (item: any) => Promise<any>, onItem: (item: any, result: any) => void) {
  let stored = 0, duplicate = 0, ignored = 0;
  if (!items.length) return { ok: false, status: 400, error: 'EMPTY_DELIVERY' };
  for (const item of items) {
    if (!item || typeof item !== 'object' || !item.monitorId || !item.checkId) {
      return { ok: false, status: 400, error: 'INVALID_DELIVERY_ITEM' };
    }
    let response;
    try { response = await record(item); }
    catch { return { ok: false, status: 503, error: 'MONITOR_EVENT_RECORD_FAILED' }; }
    const { data, error } = response || {};
    if (error || !data || typeof data !== 'object') return { ok: false, status: 503, error: 'MONITOR_EVENT_RECORD_FAILED' };
    if (data.ignored) { ignored++; continue; }
    if (data.duplicate) { duplicate++; continue; }
    if (!data.id) return { ok: false, status: 503, error: 'MONITOR_EVENT_RECEIPT_MISSING' };
    onItem(item, data);
    stored++;
  }
  return { ok: true, status: 200, stored, duplicate, ignored };
}

// Compare the vendor's GET response with the exact registered subscription.
// Do not retain vendor headers, credentials, page bodies or webhook secrets.
export function inspectMonitor(raw: any, wanted: {id:string;urls:string[];cron:string;webhook:string}) {
  const doc = raw?.data?.monitor ?? raw?.data ?? raw?.monitor;
  if (!doc || doc.id !== wanted.id || typeof doc.status !== 'string' || !Array.isArray(doc.targets)) return {state:'unknown',reason:'REMOTE_SHAPE_UNVERIFIED'};
  const urls = new Set<string>();
  for (const target of doc.targets) {
    if (target?.type !== 'scrape' || !Array.isArray(target.urls) || !target.urls.every((v: unknown) => typeof v === 'string')) return {state:'unknown',reason:'TARGET_UNVERIFIED'};
    for (const url of target.urls) urls.add(url);
  }
  const expected = new Set(wanted.urls);
  const matched = wanted.urls.filter(v => urls.has(v)).length;
  const events = doc.webhook?.events;
  const config = typeof doc.schedule?.cron === 'string' && typeof doc.schedule?.timezone === 'string' &&
    typeof doc.webhook?.url === 'string' && Array.isArray(events);
  const state = !config ? 'unknown' : doc.status === 'active' && matched === expected.size && urls.size === expected.size &&
    doc.schedule.cron === wanted.cron && doc.schedule.timezone === 'UTC' && doc.webhook.url === wanted.webhook &&
    ['monitor.page','monitor.check.completed'].every(k => events.includes(k)) ? 'verified' : 'drift';
  return {state,expected:expected.size,remote:urls.size,matched,active:doc.status==='active',reason:state==='unknown'?'CONFIG_UNVERIFIED':null};
}
