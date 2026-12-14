# Guards: Engine-AdmissionSingleQueue (Platform Admin by name, 14 Dec 2026 22:55 AEDT): minimum configuration baseline for the canonical local
# rebuild. Read-only (Management API query, read_only=true). Exports only the tables in config-baseline-tables.json, which were chosen from the
# admission path's own function and trigger closure: reference tables whole, small configuration tables whole, and one university slice through
# indexed keys only (provider_id or course_id first in an index, or the slice's recent reader jobs, evidence and courses). One try per table, a
# 60-second limit, an overall budget, and a stop after three failures in a row, so a busy production database is never pressed. Personal and
# secret-looking columns are dropped and listed. Output: JSON files for an Actions artifact kept one day; nothing is committed or changed.
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request

REF = os.environ['PROJECT_REF']
TOKEN = os.environ['SUPABASE_ACCESS_TOKEN']
OUT = sys.argv[1]
HERE = os.path.dirname(os.path.abspath(__file__))
SLICE = os.environ.get('SLICE_CRICOS', '').strip().upper()
ONLY = {x.strip() for x in os.environ.get('ONLY_TABLES', '').split(',') if x.strip()}
BUDGET = time.time() + 25 * 60
COLUMN = re.compile(r'(email|phone|mobile|password|secret|token|api_key|apikey|key_hash|ip_addr|ip_address|user_agent|first_name|last_name|full_name|'
                    r'given_name|family_name|date_of_birth|dob|address_line|street|postcode|requested_by|actor|reporter|approved_by|reviewed_by|'
                    r'decided_by|created_by|updated_by|user_id|auth_uid|uid|actor_id|reviewer|decided_by_user|locked_by)$', re.I)
CAP = 5000


def q(sql):
    req = urllib.request.Request(f'https://api.supabase.com/v1/projects/{REF}/database/query',
                                 data=json.dumps({'query': "set local statement_timeout = '55s'; " + sql, 'read_only': True}).encode(),
                                 headers={'Authorization': 'Bearer ' + TOKEN, 'Content-Type': 'application/json'})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        raise RuntimeError(f'HTTP {e.code}: {e.read()[:160].decode("utf-8", "replace")}')


def ident(s):
    return '.'.join('"' + p.replace('"', '""') + '"' for p in s.split('.'))


def lit(xs):
    return ','.join("'" + x.replace("'", "''") + "'" for x in xs) or 'null'


plan = json.load(open(os.path.join(HERE, 'config-baseline-tables.json')))
os.makedirs(OUT, exist_ok=True)
ctx = {}
if SLICE:
    if not re.fullmatch(r'[0-9A-Z]{4,10}', SLICE):
        raise SystemExit('refused slice code')
    r = q(f"""select distinct c.provider_id::text p from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
               where lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = '{SLICE}' and c.lifecycle_status = 'active'""")
    if len(r) != 1:
        raise SystemExit(f'slice code resolves to {len(r)} universities')
    p = r[0]['p']
    ctx['provider'] = p
    ctx['courses'] = [x['id'] for x in q(f"select id::text from catalogue.courses where provider_id = '{p}'")]
    jobs = q(f"""select job_id::text j, array_agg(distinct evidence_id::text) e from pipeline.admit_ready_items where provider_id = '{p}'
                  group by job_id order by max(queued_at) desc limit 40""")
    ctx['jobs'] = [x['j'] for x in jobs]
    ctx['evidence'] = sorted({e for x in jobs for e in x['e']})
subs = {'jobs': lit(ctx.get('jobs', [])), 'evidence': lit(ctx.get('evidence', [])), 'courses': lit(ctx.get('courses', [])),
        'courses_text': lit(ctx.get('courses', []))}
manifest, fails = [], 0
for item in plan:
    t, mode = item['table'], item['mode']
    name = item.get('file', t)
    if ONLY and name not in ONLY:
        continue
    entry = {'table': t, 'file': name, 'mode': mode}
    if time.time() > BUDGET or fails >= 3:
        entry['kind'] = 'stopped_budget'
        manifest.append(entry)
        continue
    if mode in ('provider', 'course', 'derived') and not ctx:
        entry['kind'] = 'no_slice'
        manifest.append(entry)
        continue
    try:
        cols = [x['c'] for x in q(f"select attname c from pg_attribute where attrelid = '{t}'::regclass and attnum > 0 and not attisdropped order by attnum")]
        keep = [c for c in cols if not COLUMN.search(c)]
        entry['dropped_columns'] = [c for c in cols if COLUMN.search(c)]
        where = {'provider': f"provider_id = '{ctx.get('provider')}'", 'course': f"course_id in ({subs['courses']})",
                 'derived': item.get('where', '').format(**subs)}.get(mode)
        sql = f"select coalesce(json_agg(x), '[]'::json) rows from (select {', '.join(ident(c) for c in keep)} from {ident(t)}"
        sql += (f' where {where} limit {CAP}' if where else f' limit {CAP * 4}') + ') x'
        rows = q(sql)[0]['rows']
        with open(os.path.join(OUT, f'{name}.json'), 'w', encoding='utf-8') as f:
            json.dump({'table': t, 'columns': keep, 'rows': rows}, f, ensure_ascii=False, default=str)
        entry.update({'kind': 'ok', 'rows': len(rows)})
        fails = 0
    except Exception as e:  # recorded, never guessed
        entry.update({'kind': 'failed', 'error': str(e)[:200]})
        fails += 1
    manifest.append(entry)
with open(os.path.join(OUT, 'MANIFEST.json'), 'w', encoding='utf-8') as f:
    json.dump({'project': REF, 'slice_cricos': SLICE, 'slice_provider': ctx.get('provider'), 'slice_jobs': len(ctx.get('jobs', [])),
               'slice_evidence': len(ctx.get('evidence', [])), 'at': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), 'tables': manifest}, f, indent=1)
kinds = {}
for m in manifest:
    kinds[m['kind']] = kinds.get(m['kind'], 0) + 1
print(json.dumps({'tables': len(manifest), 'kinds': kinds, 'rows': sum(m.get('rows', 0) for m in manifest)}))
