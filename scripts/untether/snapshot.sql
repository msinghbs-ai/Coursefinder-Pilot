-- CF-247 UNTETHER-01 phase 1 (Untether-Inventory): read-only snapshot of the live catalogue for scripts/untether-inventory.mjs.
-- It reads and changes nothing. It returns one row with one JSON column, "snapshot". Function bodies are not returned: only the
-- names each body refers to, and counts of literal kinds (never the literal values; the admin repository is public).
with
sch(n) as (values ('security'),('public'),('pipeline'),('api'),('l4_api'),('portal'),('scholarship'),('search'),('catalogue'),('admin_api'),('publishing'),('ref'),('ranking'),('private'),('hygiene'),('archive')),
fns as (
  select p.oid, n.nspname s, p.proname n, replace(oidvectortypes(p.proargtypes), ', ', ',') a, p.prokind k, l.lanname lang, p.prosecdef sd, p.provolatile vol, p.prosrc src
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace join pg_language l on l.oid = p.prolang
  where n.nspname in (select n from sch) and p.prokind in ('f','p')
    and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')),
rels as (
  select c.oid, n.nspname s, c.relname n, c.relkind k, greatest(c.reltuples, 0)::bigint est
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname in (select n from sch) and c.relkind in ('r','p','v','m','f')
    and not exists (select 1 from pg_depend d where d.objid = c.oid and d.deptype = 'e')),
known(name) as (select distinct n from fns union select distinct n from rels),
toks as (
  select distinct f.oid, t[1] tok from fns f, regexp_matches(f.src, '([a-z_][a-z0-9_]{2,})', 'g') t),
refs as (
  select t.oid, array_agg(distinct t.tok order by t.tok) names
  from toks t join known k on k.name = t.tok join fns f on f.oid = t.oid where t.tok <> f.n group by t.oid),
lits as (
  select f.oid, jsonb_strip_nulls(jsonb_build_object(
    'uuid', nullif((select count(*) from regexp_matches(f.src, '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}', 'gi')), 0),
    'host', nullif((select count(*) from regexp_matches(f.src, 'https?://[a-z0-9.-]+|[a-z0-9-]+\.(edu|ac|edu\.au|ac\.nz|ac\.uk)\M', 'gi')), 0),
    'country_branch', nullif((select count(*) from regexp_matches(f.src, '(iso_alpha2|country_code|country)\s*(=|<>|!=|in)\s*\(?\s*''[A-Z]{2}''', 'gi')), 0),
    'institution_name', nullif((select count(*) from regexp_matches(f.src, '''[^''\n]{0,60}(University|College|Institute|TAFE|Polytechnic|Academy)[^''\n]{0,60}''', 'g')), 0),
    'course_code', nullif((select count(*) from regexp_matches(f.src, '''[0-9]{6}[A-Z]''', 'g')), 0),
    'pattern', nullif((select count(*) from regexp_matches(f.src, '(~\*?|similar to|regexp_[a-z]+\([^,]+,)\s*''', 'gi')), 0),
    'word_list', nullif((select count(*) from regexp_matches(f.src, 'array\[\s*''[^'']*''\s*,\s*''[^'']*''\s*,\s*''', 'gi')), 0),
    'amount', nullif((select count(*) from regexp_matches(f.src, '[^0-9a-z_][0-9]{3,}\.[0-9]{2}[^0-9]', 'g')), 0),
    'date', nullif((select count(*) from regexp_matches(f.src, '''20[0-9]{2}-[01][0-9]-[0-3][0-9]', 'g')), 0))) lit
  from fns f),
jobs as (
  select j.jobname n, j.active, j.schedule, array(select distinct t[1] from regexp_matches(j.command, '([a-z_][a-z0-9_]{2,})', 'g') t where t[1] in (select name from known)) refs,
    (j.command ~* 'net\.http_post|functions/v1/') edge, substring(j.command from 'functions/v1/([a-z0-9-]+)') edge_fn
  from cron.job j)
select jsonb_build_object(
  'taken_at', now(),
  'migration_head', (select max(version) from supabase_migrations.schema_migrations),
  'functions', (select jsonb_agg(jsonb_build_object('s', f.s, 'n', f.n, 'a', f.a, 'k', f.k, 'lang', f.lang, 'sd', f.sd, 'len', length(f.src), 'vol', f.vol,
                  'w', f.src ~* '\m(insert\s+into|update\s+[a-z_."]+\s+set|delete\s+from|merge\s+into|truncate|cron\.(schedule|alter_job|unschedule)|net\.http_post)\M',
                  'refs', coalesce(r.names, '{}'), 'lit', l.lit) order by f.s, f.n, f.a) from fns f left join refs r on r.oid = f.oid left join lits l on l.oid = f.oid),
  'relations', (select jsonb_agg(jsonb_build_object('s', s, 'n', n, 'k', k, 'est', est) order by s, n) from rels),
  'jobs', (select jsonb_agg(jsonb_build_object('n', n, 'active', active, 'schedule', schedule, 'refs', refs, 'edge_fn', edge_fn) order by n) from jobs),
  'triggers', (select jsonb_agg(jsonb_build_object('rel', c.relnamespace::regnamespace::text || '.' || c.relname, 'fn', p.proname, 'name', t.tgname))
                 from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_proc p on p.oid = t.tgfoid where not t.tgisinternal),
  'view_refs', (select jsonb_agg(distinct jsonb_build_object('view', v.relnamespace::regnamespace::text || '.' || v.relname, 'ref', coalesce(rc.relname, rp.proname)))
                 from pg_rewrite rw join pg_class v on v.oid = rw.ev_class join pg_depend d on d.objid = rw.oid and d.classid = 'pg_rewrite'::regclass
                 left join pg_class rc on d.refclassid = 'pg_class'::regclass and rc.oid = d.refobjid and rc.oid <> v.oid
                 left join pg_proc rp on d.refclassid = 'pg_proc'::regclass and rp.oid = d.refobjid
                 where v.relkind in ('v','m') and v.relnamespace::regnamespace::text in (select n from sch) and coalesce(rc.relname, rp.proname) is not null),
  'rollup_targets', (select jsonb_agg(jsonb_build_object('n', t.legacy_job, 'mode', t.mode, 'enabled', t.enabled,
                  'refs', array(select distinct m[1] from regexp_matches(t.call_sql, '([a-z_][a-z0-9_]{2,})', 'g') m where m[1] in (select name from known)))) from pipeline.rollup_targets t),
  'admission_rules', (select jsonb_agg(jsonb_build_object('n', a.rule_code, 'enabled', a.enabled,
                  'refs', array(select distinct m[1] from regexp_matches(to_jsonb(a)::text, '([a-z_][a-z0-9_]{2,})', 'g') m where m[1] in (select name from known)))) from pipeline.admission_rules a),
  'register', (select jsonb_agg(jsonb_build_object('kind', r.kind, 'n', r.name, 'status', r.status, 'replaced_by', r.replaced_by, 'retire_after', r.retire_after)) from pipeline.component_register r),
  'settings', (select jsonb_agg(jsonb_build_object('toolset', s.toolset_key, 'key', s.key, 'used_by', s.used_by) order by s.toolset_key, s.key) from pipeline.platform_toolset_settings s),
  'edge_calls', (select jsonb_agg(jsonb_build_object('fn', e.fn, 'calls', e.calls, 'last', e.last))
                 from (select function_name fn, count(*) calls, max(created_at) last from pipeline.platform_edge_calls group by 1) e),
  'edge_calls_since', (select min(created_at) from pipeline.platform_edge_calls),
  'consumer', (select jsonb_agg(jsonb_build_object('kind', b.kind, 'n', replace(b.name, ', ', ',')) order by b.kind, b.name) from pipeline.consumer_api_baseline b)
) as snapshot;
