-- CF-247 s2058 MAINT-05 release check: the proof code a field depends on, removed keys, and active-mapping comparisons only
-- (Engine/UI-ReaderGateMaintenance, admin #3498, #3664; PC-V743-ACCEPT-0025, admin #3738).
-- s2055 dated each field's proof code by manifest keys named d74_<field>_proofs* and three shared page binders, and only over the new manifest's keys.
-- PC found two gaps: helpers a proof calls (for example d74_fee_period_proved_v1, d74_fee_other_period_v1) were missed, and a removed key was never seen.
-- It also counted stored comparisons of jobs whose mapping is no longer active (s2052 only stopped new selection).
--   * Dependencies are found, not listed: the roots of a field are the comparison functions that call its proofs (d74_proof_compare*_v<n> whose source
--     calls d74_<stem>_proofs_*); the closure adds every D74 manifest function called from a function already in it, by name, transitively. Another
--     field's proof functions are not entered, so a change to one field's proofs never ages another field's comparisons.
--   * A declaration changes a field when any key of the union of its manifest and the one before it differs and that key's function is in the field's
--     closure, or names one of its proof functions (a removed proof).
--   * A comparison of a job whose mapping is not active now (security.d74_job_read_active_module_v1, as s2052) counts as neither current nor stale; the
--     report gives inactive_mapping_jobs per field and build.
-- Read-only; no comparison is forced; no threshold or setting changes. Functions outside the D74 manifest are not dated (they have no declaration).
-- Replaces: security.reader_build_release_check_v1(text) (guarded edits on the s2055 body)
-- Retires: nothing
do $g$
declare d text; n int;
  a1 text := $o$  -- CF-247 s2055: when each field's proof code last changed (D74 build declarations; the field's proof functions and the shared page binding)
  with dl as (select x.declared_at, x.manifest, lag(x.manifest) over (order by x.id) prev from pipeline.d74_build_identity x),
       f(field, stem) as (values ('fees', 'fee'), ('english', 'english'), ('intakes', 'intake'), ('deadline', 'deadline'), ('duration', 'duration'))
  select coalesce(jsonb_object_agg(f.field, s.since) filter (where s.since is not null), '{}'::jsonb) into v_code_since
    from f cross join lateral (
      select max(dl.declared_at) since from dl cross join lateral jsonb_object_keys(dl.manifest) k
       where dl.prev is not null and dl.manifest -> k is distinct from dl.prev -> k
         and (k ~ ('^d74_' || f.stem || '_proofs') or k ~ '^d74_(candidate_pages|candidate_rows_pages|course_pages)_v1\(')) s;
$o$;
  b1 text := $o$  -- CF-247 s2058: when each field's proof code last changed: the declarations that changed (or removed) a function in the field's dependency closure
  with recursive dl as (select x.declared_at, x.manifest, lag(x.manifest) over (order by x.id) prev from pipeline.d74_build_identity x),
       f(field, stem) as (values ('fees', 'fee'), ('english', 'english'), ('intakes', 'intake'), ('deadline', 'deadline'), ('duration', 'duration')),
       mk as (select distinct split_part(k, '(', 1) name from pipeline.d74_build_identity x cross join lateral jsonb_object_keys(x.manifest) k where k ~ '^d74_'),
       src as (select p.proname::text name, string_agg(p.prosrc, ' ') src from pg_proc p join pg_namespace s on s.oid = p.pronamespace and s.nspname = 'security'
                where p.proname::text in (select name from mk) group by 1),
       dep(field, name) as (
         select f.field, c.name from f join src c on c.name ~ '^d74_proof_compare(_rows)?_v[0-9]+$' and c.src ~ ('d74_' || f.stem || '_proofs_[a-z0-9_]*\(')
         union
         select dep.field, m.name from dep join src on src.name = dep.name join mk m on m.name <> dep.name and position(m.name || '(' in src.src) > 0
          where not exists (select from f o where o.field <> dep.field and m.name ~ ('^d74_' || o.stem || '_proofs')))
  select coalesce(jsonb_object_agg(f.field, s.since) filter (where s.since is not null), '{}'::jsonb) into v_code_since
    from f cross join lateral (
      select max(dl.declared_at) since from dl cross join lateral jsonb_object_keys(dl.manifest || coalesce(dl.prev, '{}'::jsonb)) k
       where dl.prev is not null and dl.manifest -> k is distinct from dl.prev -> k
         and (split_part(k, '(', 1) in (select dep.name from dep where dep.field = f.field) or k ~ ('^d74_' || f.stem || '_proofs'))) s;
$o$;
  a2 text := $o$             cur as (select k.provider_id,$o$;
  b2 text := $o$             act as (select k.provider_id, k.job_id, k.field, security.d74_job_read_active_module_v1(k.provider_id, k.job_id, k.field) active  /* CF-247 s2058 */
                       from (select distinct provider_id, job_id, field from q) k),
             cur as (select k.provider_id,$o$;
  a3 text := $o$current_sha  /* CF-247 s2055 */$o$;
  b3 text := $o$current_sha,  /* CF-247 s2055 */
               coalesce(a.active, false) active_map  /* CF-247 s2058 */$o$;
  a4 text := $o$c.reporting_year is not distinct from q.reporting_year) x$o$;
  b4 text := $o$c.reporting_year is not distinct from q.reporting_year
                  left join act a on a.provider_id = q.provider_id and a.job_id = q.job_id and a.field = q.field) x$o$;
  a5 text := $o$count(distinct x.job_id) filter (where x.current_sha) jobs,$o$;
  b5 text := $o$count(distinct x.job_id) filter (where x.current_sha and x.active_map) jobs,$o$;
  a6 text := $o$filter (where x.current_sha and x.equal is distinct from true) unequal,$o$;
  b6 text := $o$filter (where x.current_sha and x.active_map and x.equal is distinct from true) unequal,$o$;
  a7 text := $o$count(distinct x.job_id) filter (where not x.current_sha) stale$o$;
  b7 text := $o$count(distinct x.job_id) filter (where not x.current_sha and x.active_map) stale,
           count(distinct x.job_id) filter (where not x.active_map) inactive$o$;
  a8 text := $o$'stale_jobs', e.stale,$o$;
  b8 text := $o$'stale_jobs', e.stale, 'inactive_mapping_jobs', e.inactive,$o$;
begin
  d := pg_get_functiondef('security.reader_build_release_check_v1(text)'::regprocedure);
  if md5(d) <> '308588f14af7d287ea3c150395eadb63' then raise exception 's2058: the live release check is not the s2055 body (md5 %)', md5(d); end if;
  select count(*) into n from unnest(array[a1, a2, a3, a4, a5, a6, a7, a8]) a(x) where (length(d) - length(replace(d, a.x, ''))) / length(a.x) = 1;
  if n <> 8 then raise exception 's2058: anchors found once: % of 8', n; end if;
  d := replace(d, a1, b1); d := replace(d, a2, b2); d := replace(d, a3, b3); d := replace(d, a4, b4);
  d := replace(d, a5, b5); d := replace(d, a6, b6); d := replace(d, a7, b7); d := replace(d, a8, b8);
  execute d;
end $g$;
