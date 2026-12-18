-- CF-247 s2033: rolled back. The delivery reader reads nothing without a pattern, maps a printed label only through the configured words, holds
-- unmapped labels and pages naming two modes, drops excluded quotes, and the batch writes only a first fill with a receipt. The fixture page and
-- rules exist only inside this transaction.
do $t$
declare pr uuid; jb uuid; lbl text; yr int := security.d74_reporting_year_v1(); m1 text; m2 text; n int; n2 int; res jsonb; r record; bad text;
begin
  for pr, jb in
    select distinct on (p.id) p.id, j.id from pipeline.reader_job_manifests mf join pipeline.reader_jobs j on j.id = mf.job_id
      cross join lateral jsonb_array_elements(mf.mappings) map
      join catalogue.providers p on p.id = case when pg_input_is_valid(map->>'provider_id', 'uuid') then (map->>'provider_id')::uuid end and p.lifecycle_status = 'active'
     where j.state = 'done' and j.route = 'fields_v1' and coalesce(j.finished_at, j.created_at) > now() - interval '7 days'
     order by p.id, j.finished_at desc limit 60
  loop
    select substring(pg.printed from 'Delivery mode: ([^\n]+)') into lbl from security.d74_course_pages_v1(pr, jb) pg
     where pg.printed ~ 'Delivery mode: [^\n]+' limit 1;
    exit when lbl is not null;
  end loop;
  if lbl is null then raise exception 'CF-DBTEST-PASSED s2033 (no fixture page with a delivery line in the look-back)'; end if;
  select min(c.delivery_mode), max(c.delivery_mode) into m1, m2 from catalogue.courses c where nullif(btrim(c.delivery_mode), '') is not null;

  -- default off: no pattern, no rows
  delete from pipeline.reader_rules where field = 'delivery';
  select count(*) into n from security.d74_delivery_proofs_v1(pr, jb, yr);
  if n <> 0 then raise exception 'rows without a pattern: %', n; end if;

  insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason)
  values ('provider', pr, 'delivery', 'delivery_patterns', jsonb_build_array('Delivery mode: ([^\n]+)'), 'active', 's2033 test');
  -- no words: every page held as unknown
  select count(*), count(*) filter (where reason <> 'DELIVERY_WORDS_UNKNOWN' and reason not in ('RETAINED_HASH_MISMATCH', 'DOMESTIC_VIEW_SELECTED', 'OFFICIAL_COURSE_BINDING_MISSING'))
    into n, n2 from security.d74_delivery_proofs_v1(pr, jb, yr);
  if n = 0 or n2 <> 0 then raise exception 'unmapped labels not held: rows % other %', n, n2; end if;

  -- mapped: the label means one catalogue mode; the reason is a protected outcome or a verified row with that mode
  insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason)
  select 'provider', pr, 'delivery', 'delivery_mode_words', jsonb_agg(distinct lower(btrim(x)) || '=' || m1), 'active', 's2033 test'
    from (select substring(pg.printed from 'Delivery mode: ([^\n]+)') x from security.d74_course_pages_v1(pr, jb) pg where pg.printed ~ 'Delivery mode: [^\n]+') z;
  for r in select * from security.d74_delivery_proofs_v1(pr, jb, yr) loop
    if r.reason in ('ROW_VERIFIED', 'FIELD_ALREADY_FILLED', 'CAMPUS_MODE_DISAGREES', 'MANUAL_LOCK') and r.delivery_mode is distinct from m1 then
      raise exception 'mapped row with the wrong mode: % %', r.delivery_mode, r.reason; end if;
    if r.reason = 'ROW_VERIFIED' and exists (select from catalogue.courses c where c.id = r.course_id and nullif(btrim(c.delivery_mode), '') is not null) then
      raise exception 'filled course verified'; end if;
    if r.reason = 'ROW_VERIFIED' and exists (select from catalogue.course_campuses cc where cc.course_id = r.course_id
                                               and nullif(btrim(cc.delivery_mode), '') is not null and cc.delivery_mode <> r.delivery_mode) then
      raise exception 'campus disagreement verified'; end if;
  end loop;

  -- two modes on one page: held
  if m1 <> m2 then
    update pipeline.reader_rules set value = value || jsonb_build_array('(?:Delivery )(mode): ') where provider_id = pr and field = 'delivery' and rule_key = 'delivery_patterns';
    update pipeline.reader_rules set value = value || jsonb_build_array('mode=' || m2) where provider_id = pr and field = 'delivery' and rule_key = 'delivery_mode_words';
    select string_agg(reason, ',') into bad from security.d74_delivery_proofs_v1(pr, jb, yr)
     where reason not in ('DELIVERY_AMBIGUOUS', 'RETAINED_HASH_MISMATCH', 'DOMESTIC_VIEW_SELECTED', 'OFFICIAL_COURSE_BINDING_MISSING');
    if bad is not null then raise exception 'two modes not held: %', bad; end if;
    update pipeline.reader_rules set value = jsonb_build_array('Delivery mode: ([^\n]+)') where provider_id = pr and field = 'delivery' and rule_key = 'delivery_patterns';
  end if;

  -- an excluded quote is not evidence
  insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason)
  values ('provider', pr, 'delivery', 'delivery_exclude_patterns', jsonb_build_array('Delivery mode'), 'active', 's2033 test');
  select count(*) into n from security.d74_delivery_proofs_v1(pr, jb, yr);
  if n <> 0 then raise exception 'excluded quotes still read: %', n; end if;
  delete from pipeline.reader_rules where provider_id = pr and field = 'delivery' and rule_key = 'delivery_exclude_patterns';

  -- the dispatcher and batch: compile, run, and write only a first fill with its receipt
  perform * from security.d74_extra_candidates_v1(yr, 5);
  res := security.d74_delivery_batch_v1(pr, jb, yr, 5);
  if exists (select from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
              where b.provider_id = pr and b.job_id = jb and b.field = 'delivery' and d.reason = 'ADMITTED'
                and not exists (select from pipeline.admin_control_events e where e.id = d.receipt_id and e.detail->'after'->>'delivery_mode' = m1)) then
    raise exception 'admitted row without its receipt'; end if;
  raise exception 'CF-DBTEST-PASSED s2033 fixture % job % batch %', left(lbl, 30), jb, left(res::text, 300);
end $t$;
