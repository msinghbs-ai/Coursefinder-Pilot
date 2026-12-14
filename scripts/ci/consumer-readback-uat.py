#!/usr/bin/env python3
# CF-247 s1958 Engine-ConsumerReadbackUAT (Platform Admin, 15 Dec 2026 05:40 AEDT): a restricted, read-only consumer check of Website v3 and
# Zoho v3 for nominated course codes. It compares, for each code, the canonical value held in the catalogue (2027 international tuition and
# the 2027 dated intakes), the latest engine receipt for the course, and the course as the two signed-in consumer APIs return it.
#
# Credentials (s935): two dedicated keys, uat_readback_website_v3 and uat_readback_zoho_v3, one per consumer and version. Each run makes a
# fresh random token in memory, stores only its SHA-256 on its key row, uses it for the read-only `course` action, and switches the key off
# again before it ends (also on failure). No token is printed, logged, written to a file or kept: the only stored credential the run uses is
# the existing SUPABASE_ACCESS_TOKEN repository secret. The run writes nothing else: no catalogue value, no consumer setting, no API shape.
# Output names only the compared fields. Exit 1 on any mismatch or refusal.
import hashlib, json, os, re, secrets, sys, time, urllib.request, urllib.error

REF = os.environ['REF']
MGMT = os.environ['SUPABASE_ACCESS_TOKEN']
CODES_IN = os.environ.get('COURSE_CODES', '')
YEAR = int(os.environ.get('REPORTING_YEAR') or 2027)
FN = f'https://{REF}.supabase.co/functions/v1'
KEYS = {'website': 'uat_readback_website_v3', 'zoho': 'uat_readback_zoho_v3'}  # fixed: the two dedicated UAT keys (s935)
MAX_CODES = 20  # fixed: a bounded, nominated list (Platform Admin 05:40)
RATE = 10       # fixed: the UAT keys' own rate per minute, far under every consumer's


def q(sql):
    body = json.dumps({'query': sql}).encode()
    req = urllib.request.Request(f'https://api.supabase.com/v1/projects/{REF}/database/query', data=body, method='POST',
                                 headers={'Authorization': f'Bearer {MGMT}', 'Content-Type': 'application/json'})
    with urllib.request.urlopen(req, timeout=60) as r:  # fixed: API time-out
        return json.loads(r.read() or b'[]')


def lit(s):
    return "'" + s.replace("'", "''") + "'"


def call(platform, token, code):
    payload = {'action': 'course', 'course_code': code} if platform == 'website' else {'action': 'course', 'cricos_course_code': code}
    req = urllib.request.Request(f'{FN}/{platform}-api-v3', data=json.dumps(payload).encode(), method='POST',
                                 headers={'Authorization': f'Bearer {token}', 'Content-Type': 'application/json'})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:  # fixed: API time-out
            return r.status, r.headers.get('x-request-id'), json.loads(r.read())
    except urllib.error.HTTPError as e:
        try:
            err = json.loads(e.read()).get('error', {}).get('code')
        except Exception:
            err = None
        return e.code, e.headers.get('x-request-id'), {'error': err}


def view(doc):
    item = (doc or {}).get('item') or {}
    t = item.get('tuition') or {}
    dates = sorted({i.get('start_date') for i in (item.get('intakes') or [])
                    if i.get('start_date') and str(i.get('start_date')).startswith(str(YEAR))})
    return {'amount': None if t.get('amount') is None else float(t['amount']), 'year': t.get('year'), 'basis': t.get('basis'),
            'dates': dates, 'projection_at': (item.get('freshness') or {}).get('projection_updated_at')}


def main():
    codes = [c.strip().upper() for c in CODES_IN.split(',') if c.strip()]
    if not codes or len(codes) > MAX_CODES or len(set(codes)) != len(codes) or any(not re.fullmatch(r'[0-9]{6}[0-9A-Z]', c) for c in codes):
        print(f'::error::course_codes must be 1 to {MAX_CODES} distinct CRICOS codes (six digits and a letter), comma separated')
        return 2
    tokens = {p: secrets.token_hex(32) for p in KEYS}
    rows, failed = [], 0
    try:
        for p, name in KEYS.items():
            h = hashlib.sha256(tokens[p].encode()).hexdigest()
            q(f"""insert into private.api_keys (key_name, platform, api_version, consumer, token_sha256, enabled, rate_per_minute, note)
                  values ({lit(name)}, {lit(p)}, 'v3', 'S1-Build UAT read-back (Engine-ConsumerReadbackUAT): read-only course action, nominated codes',
                          {lit(h)}, false, {RATE}, 'CF-247 s1958; token made per run and switched off at its end')
                  on conflict (key_name) do nothing;
                  update private.api_keys set token_sha256 = {lit(h)}, previous_token_sha256 = null, previous_valid_until = null,
                         enabled = true, rate_per_minute = {RATE}, rotated_at = now()
                   where key_name = {lit(name)} and platform = {lit(p)} and api_version = 'v3';""")
        for code in codes:
            canon = q(f"""
              with c as (select id from catalogue.courses where course_code = {lit(code)} and lifecycle_status = 'active')
              select (select count(*) from c) n,
                (select jsonb_build_object('amount', f.amount, 'year', f.fee_year, 'basis', f.basis) from catalogue.course_fees f, c
                  where f.course_id = c.id and f.status = 'active' and f.audience = 'international' and f.fee_type = 'provider_current_tuition'
                    and f.fee_year = {YEAR} limit 1) tuition,
                (select coalesce(jsonb_agg(distinct x.start_date::text), '[]') from catalogue.course_intakes x, c
                  where x.course_id = c.id and x.intake_year = {YEAR} and x.status = 'active' and x.start_date is not null) dates,
                (select jsonb_build_object('id', e.id, 'at', e.created_at, 'table', e.detail->>'table') from pipeline.admin_control_events e, c
                  where e.action = 'pilot_write_v1' and e.detail->>'course_id' = c.id::text order by e.id desc limit 1) receipt,
                (select max(h.updated_at) from pipeline.refresh_heads h, c where h.course_id = c.id and h.projection_contract = 'courses') head_at""")[0]
            if canon['n'] != 1:
                rows.append({'code': code, 'verdict': 'NOT_ONE_ACTIVE_COURSE'}); failed += 1; continue
            got, ids = {}, {}
            for p in KEYS:
                status, rid, doc = call(p, tokens[p], code)
                ids[p] = rid
                got[p] = view(doc) if status == 200 else {'status': status, 'error': (doc or {}).get('error')}
                time.sleep(0.5)  # fixed: stay well inside the UAT key's rate
            ct = canon['tuition'] or {}
            want = {'amount': None if ct.get('amount') is None else float(ct['amount']), 'year': ct.get('year'), 'basis': ct.get('basis'),
                    'dates': sorted(canon['dates'] or [])}
            checks = {}
            for p in KEYS:
                g = got[p]
                if 'status' in g:
                    checks[p] = f"HTTP {g['status']} {g.get('error')}"; continue
                bad = [k for k in ('amount', 'year', 'basis') if want['amount'] is not None and g[k] != want[k]]
                if want['amount'] is None and g['amount'] is not None and g.get('year') == YEAR:
                    bad.append('amount_not_held')
                if g['dates'] != want['dates']:
                    bad.append('intake_dates')
                rec = canon['receipt'] or {}
                if rec.get('at') and (not g['projection_at'] or g['projection_at'] < rec['at']):
                    bad.append('projection_older_than_receipt')
                checks[p] = 'ok' if not bad else 'MISMATCH ' + ','.join(bad)
            same = 'ok' if all('status' not in got[p] for p in KEYS) and \
                {k: got['website'][k] for k in ('amount', 'year', 'basis', 'dates', 'projection_at')} == \
                {k: got['zoho'][k] for k in ('amount', 'year', 'basis', 'dates', 'projection_at')} else 'DIFFER'
            verdict = 'PASS' if checks['website'] == 'ok' and checks['zoho'] == 'ok' and same == 'ok' else 'FAIL'
            failed += verdict != 'PASS'
            rows.append({'code': code, 'canonical_tuition': want['amount'], 'canonical_dates': want['dates'],
                         'receipt': (canon['receipt'] or {}).get('id'), 'projection_head_at': canon['head_at'],
                         'website': checks['website'], 'zoho': checks['zoho'], 'website_equals_zoho': same,
                         'request_ids': ids, 'verdict': verdict})
    finally:
        for p, name in KEYS.items():
            try:
                q(f"update private.api_keys set enabled = false, token_sha256 = {lit(hashlib.sha256(secrets.token_hex(32).encode()).hexdigest())} where key_name = {lit(name)};")
            except Exception as e:  # recorded, never guessed
                print(f'::error::could not switch off {name}: {str(e)[:120]}'); failed += 1
        tokens.clear()
    left = q("select count(*) n from private.api_keys where key_name in ('uat_readback_website_v3', 'uat_readback_zoho_v3') and enabled")[0]['n']
    # the s935 guard returns one row {missing_keys, missing_versions}; a gap is an entry in either list
    cov = q("select coalesce(sum(jsonb_array_length(c->'missing_keys') + jsonb_array_length(c->'missing_versions')), 0) n from security.api_usage_coverage_v1() c")[0]['n']
    out = {'reporting_year': YEAR, 'codes': len(codes), 'passed': sum(r['verdict'] == 'PASS' for r in rows), 'failed': failed,
           'uat_keys_left_on': left, 'api_usage_coverage_gaps': cov, 'rows': rows}
    print(json.dumps(out, indent=1, default=str))
    with open(os.environ.get('GITHUB_STEP_SUMMARY', '/dev/null'), 'a') as f:
        f.write(f"## Consumer read-back (Website v3, Zoho v3), {YEAR}\n\n| Course | Tuition | Intakes | Receipt | Website v3 | Zoho v3 | Same | Verdict |\n|---|---|---|---|---|---|---|---|\n")
        for r in rows:
            f.write(f"| {r['code']} | {r.get('canonical_tuition')} | {' '.join(r.get('canonical_dates') or [])} | {r.get('receipt')} | {r.get('website')} | {r.get('zoho')} | {r.get('website_equals_zoho')} | {r['verdict']} |\n")
        f.write(f"\nUAT keys left switched on: {left}. s935 coverage gaps: {cov}.\n")
    return 1 if failed or left or cov else 0


if __name__ == '__main__':
    sys.exit(main())
