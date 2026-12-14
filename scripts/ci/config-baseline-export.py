# Guards: Engine-AdmissionSingleQueue (Platform Admin by name, 14 Dec 2026 22:55 AEDT): minimum configuration baseline for the canonical local
# rebuild. Read-only (Management API query with read_only=true). Exports reference and configuration tables and one university slice as JSON
# files for an Actions artifact with a one-day retention; nothing is committed and nothing in the project changes.
# Excluded: schemas auth, storage, vault, private, net, cron, realtime; any table whose name suggests people, contacts, credentials or logs;
# any column whose name suggests personal data or secrets (dropped, listed in MANIFEST).
import json
import os
import re
import sys
import time
import urllib.request

REF = os.environ['PROJECT_REF']
TOKEN = os.environ['SUPABASE_ACCESS_TOKEN']
OUT = sys.argv[1]
SLICE = os.environ.get('SLICE_CRICOS', '').strip().upper()
SCHEMAS = ('ref', 'pipeline', 'catalogue', 'security', 'ranking', 'scholarship', 'destination', 'pim', 'publishing', 'search', 'workflow', 'integration')
PEOPLE = re.compile(r'(contact|user|profile|person|people|student|counsell|feedback|member|invite|session|email|login|account|staff|operator|owner_note|'
                    r'secret|credential|token|api_key|apikey|password|oauth|vault|webhook)', re.I)
OPERATIONAL = re.compile(r'(log|logs|event|events|history|trace|traces|run|runs|attempt|attempts|request|requests|queue|backup|snapshot|receipt|'
                         r'notification|message|alert|outbox|inbox|usage|spend|cost|metric|sample|retired|staging|paste|_bak|_old|archive)(_|$)', re.I)
SLICE_SKIP = re.compile(r'(log|logs|history|trace|traces|backup|snapshot|notification|message|usage|spend|cost|archive|_bak|_old)(_|$)', re.I)
COLUMN = re.compile(r'(email|phone|mobile|password|secret|token|api_key|apikey|key_hash|ip_addr|ip_address|user_agent|first_name|last_name|full_name|'
                    r'given_name|family_name|date_of_birth|dob|address_line|street|postcode|created_by_email|requested_by|actor|reporter|approved_by|'
                    r'reviewed_by|decided_by|user_id|auth_uid|uid)$', re.I)
SMALL = 20000
SLICE_CAP = 5000


def q(sql):
    body = json.dumps({'query': sql, 'read_only': True}).encode()
    for attempt in range(3):
        req = urllib.request.Request(f'https://api.supabase.com/v1/projects/{REF}/database/query', data=body,
                                     headers={'Authorization': 'Bearer ' + TOKEN, 'Content-Type': 'application/json'})
        try:
            with urllib.request.urlopen(req, timeout=180) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            msg = e.read()[:200].decode('utf-8', 'replace')
            if attempt == 2:
                raise RuntimeError(f'HTTP {e.code}: {msg}')
            time.sleep(5)


def ident(s):
    return '"' + s.replace('"', '""') + '"'


tables = q("""select n.nspname s, c.relname t, greatest(c.reltuples, 0)::bigint est,
  (select json_agg(json_build_object('n', a.attname, 'ty', format_type(a.atttypid, a.atttypmod)) order by a.attnum)
     from pg_attribute a where a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped) cols
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
 where c.relkind in ('r', 'p') and not c.relispartition and n.nspname in (%s) order by 1, 2""" % ','.join("'%s'" % s for s in SCHEMAS))

slice_provider, slice_courses = None, []
if SLICE:
    if not re.fullmatch(r'[0-9A-Z]{4,10}', SLICE):
        raise SystemExit('refused slice code')
    r = q(f"""select c.provider_id::text p from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
               where lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = '{SLICE}' and c.lifecycle_status = 'active'""")
    provs = sorted({x['p'] for x in r})
    if len(provs) != 1:
        raise SystemExit(f'slice code resolves to {len(provs)} universities')
    slice_provider = provs[0]

os.makedirs(OUT, exist_ok=True)
manifest = []
for t in tables:
    s, name, cols = t['s'], t['t'], t['cols'] or []
    full = f'{s}.{name}'
    names = [c['n'] for c in cols]
    keep = [c for c in names if not COLUMN.search(c)]
    dropped = [c for c in names if COLUMN.search(c)]
    entry = {'table': full, 'estimate': t['est'], 'dropped_columns': dropped}
    if PEOPLE.search(name):
        entry['kind'] = 'excluded_people_or_credentials'
        manifest.append(entry)
        continue
    whole = s == 'ref' or (t['est'] <= SMALL and not OPERATIONAL.search(name) and s != 'catalogue')
    where = None
    if not whole and slice_provider and not SLICE_SKIP.search(name):
        if 'provider_id' in names:
            where = f"provider_id = '{slice_provider}'"
        elif 'course_id' in names:
            where = f"course_id in (select id from catalogue.courses where provider_id = '{slice_provider}')"
        elif full == 'catalogue.providers':
            whole = True
        elif full == 'catalogue.courses':
            where = f"provider_id = '{slice_provider}'"
    if not whole and where is None:
        entry['kind'] = 'not_exported'
        manifest.append(entry)
        continue
    sel = ', '.join(ident(c) for c in keep)
    sql = f'select coalesce(json_agg(x), \'[]\'::json) rows from (select {sel} from {ident(s)}.{ident(name)}'
    if where:
        sql += f' where {where}'
        order = 'id' if 'id' in names else None
        sql += (f' order by {ident(order)} desc' if order else '') + f' limit {SLICE_CAP}'
    sql += ') x'
    try:
        rows = q(sql)[0]['rows']
    except Exception as e:  # recorded, never fatal: a gap is listed, not guessed
        entry['kind'] = 'failed'
        entry['error'] = str(e)[:200]
        manifest.append(entry)
        continue
    with open(os.path.join(OUT, f'{full}.json'), 'w', encoding='utf-8') as f:
        json.dump({'table': full, 'columns': keep, 'rows': rows}, f, ensure_ascii=False, default=str)
    entry.update({'kind': 'slice' if where else 'whole', 'rows': len(rows), 'columns': keep})
    manifest.append(entry)

with open(os.path.join(OUT, 'MANIFEST.json'), 'w', encoding='utf-8') as f:
    json.dump({'project': REF, 'slice_cricos': SLICE, 'slice_provider': slice_provider, 'at': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
               'tables': manifest}, f, indent=1)
kinds = {}
for m in manifest:
    kinds[m['kind']] = kinds.get(m['kind'], 0) + 1
print(json.dumps({'tables': len(manifest), 'kinds': kinds, 'rows': sum(m.get('rows', 0) for m in manifest)}))
