-- CF-247 s2325 Scholarship-SeriesAcrossYears (UPDATE-CYCLE-V743.md section 5 piece 3; COORD-S1 releases 520 section 3 and 522 section 3; author lane S1-Build-3; S1-Build numbers, merges and
-- deploys). Database only. Generic engine: no university, country, award, phrase or date is written here.
--   An award that closes stays on the website, because the only route that takes closed awards off takes all of them at once; and "2028 X" is another series than "2027 X", so both would show.
--   (1) security.scholarship_series_v1: the series of an award's name without its year, and the year. security.scholarship_rounds_v1: the rounds of each series in order; the first one is the one
--       to show: an open round before a closed one, a round of the year in force or later before a past one, then as before, then the earliest year. The publishing check
--       (security.scholarship_publishability_for_v1, "another edition of this scholarship is listed") now takes its order from there. Matching a page to a record is not changed.
--   (2) security.scholarship_close_named_v1: takes closed awards off, by a named list of ids, one receipt each. An award that is not closed, is rolling, has an open round on record, or whose own
--       page as last read gives a later closing date is held by name and stays.
--   (3) security.scholarship_next_round_v1: for named awards, the next round takes the place. A later round read from the award's own page is written on the same record, through the page writer that
--       exists (scholarship_sweep_apply_v1); the round before is kept in its history. Otherwise the first round of its series is shown and the series' other rounds are taken off. All in one step
--       with a receipt for each change; a round that does not pass the publishing checks changes nothing. The same round again writes nothing.
--   (4) security.scholarship_round_put_back_v1: undoes any of these by its receipt.
--   (2) and (3) are previews unless asked to write. Nothing calls them by itself.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule row or schedule. No temporary objects. No award is shown or taken off by this file. Spend: none.
-- Replaces: security.scholarship_publishability_for_v1 (md5 dc2d742d), by one exact replacement, found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2325-scholarship-series-across-years-contract.spec.mjs; rolled-back database test supabase/tests/s2325_scholarship_series_across_years.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.scholarship_publishability_for_v1(uuid[])'::regprocedure)) is distinct from 'dc2d742d9e60ce00210da479c6ce1485' then raise exception 's2325 pre-flight: the publishing check is not the live definition this change reads'; end if;
  if md5(pg_get_functiondef('security.scholarship_series_key_v1(text)'::regprocedure)) is distinct from '84023e0fce526e203472f41a61376b67' then raise exception 's2325 pre-flight: the series key is not the live definition this change reads'; end if;
  if to_regprocedure('security.scholarship_close_named_v1(uuid[],text,boolean,text)') is not null then raise exception 's2325 pre-flight: the route already exists'; end if;
  perform set_config('s2325.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

-- (1)
create function security.scholarship_series_v1(p_name text)
returns table (series text, round_year integer)
language sql immutable set search_path to ''
as $function$
  -- CF-247 s2325: the words of the live series key without a year; the year is the last one the whole name gives
  with k as (select security.scholarship_series_key_v1(p_name) key),
  w as (select t.x, t.o, case when length(t.x) = 4 and t.x ~ '^[[:digit:]]+$' then t.x::integer between 2001 and 2099 else false end is_year  -- fixed: a year of this century
          from k cross join lateral regexp_split_to_table(k.key, '[^[:alnum:]]+') with ordinality t(x, o) where t.x <> '')
  select coalesce((select string_agg(w.x, ' ' order by w.o) from w where not w.is_year), (select k.key from k)),
         (select max(y.x::integer) from regexp_split_to_table(coalesce(p_name, ''), '[^[:alnum:]]+') y(x) where length(y.x) = 4 and y.x ~ '^[[:digit:]]+$' and y.x::integer between 2001 and 2099)  -- fixed: a year of this century
$function$;
comment on function security.scholarship_series_v1(text) is 'CF-247 s2325: the series of an award''s name without its year, and the round year the name gives.';

create function security.scholarship_rounds_v1(p_ids uuid[])
returns table (scholarship_id uuid, provider_id uuid, series text, round_year integer, closed boolean, rn bigint)
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2325: every active award of the providers of p_ids (null: of all), in the order of its series; rn 1 is the round to show
  select q.id, q.provider_id, q.series, q.round_year, q.closed,
         row_number() over (partition by q.provider_id, q.series order by q.closed, coalesce(q.round_year < q.in_force, false), q.edition, q.round_year nulls first, q.updated_at desc, q.id::text)
    from (select s.id, s.provider_id, r.series, r.round_year, security.scholarship_closed_v1(s.application_close_date, s.application_close_precision) closed, s.updated_at,
                 security.scholarship_series_key_v1(s.name) is distinct from lower(btrim(regexp_replace(s.name, '[[:space:]]+', ' ', 'g'))) edition,  -- a name that carries a term or an amount comes after the plain one, as before
                 (select security.d74_reporting_year_v1()) in_force
            from scholarship.scholarships s cross join lateral security.scholarship_series_v1(s.name) r
           where s.lifecycle_status = 'active' and (p_ids is null or s.provider_id in (select s1.provider_id from scholarship.scholarships s1 where s1.id = any (p_ids)))) q
$function$;
comment on function security.scholarship_rounds_v1(uuid[]) is 'CF-247 s2325: the rounds of each award series of the providers of the awards named (null: of all), in order; rn 1 is the round to show.';

do $edit$
declare d text := pg_get_functiondef('security.scholarship_publishability_for_v1(uuid[])'::regprocedure); a text := $a$    left join (select q.id, row_number() over (partition by q.provider_id, q.k order by q.placeholder, q.edition, q.past_year, q.ts desc, q.id::text) rn
                 from (select s0.id, s0.provider_id, security.scholarship_series_key_v1(s0.name) k,
                              0 placeholder,
                              (s0.name ~* '^\s*(\d{4}\s*[-:]|(semester|sem|trimester|term|intake)\s*\d)')::int edition,
                              (coalesce(substring(s0.name from '(20\d\d)')::int, 9999) < extract(year from now())::int)::int past_year,
                              s0.updated_at ts
                         from scholarship.scholarships s0 where s0.lifecycle_status='active'
                          and (p_ids is null or s0.provider_id in (select s1.provider_id from scholarship.scholarships s1 where s1.id = any(p_ids)))) q) ed on ed.id=s.id$a$;
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 's2325: the order of the editions is not found exactly once'; end if;
  execute replace(d, a, $b$    left join security.scholarship_rounds_v1(p_ids) ed on ed.scholarship_id = s.id  -- CF-247 s2325: the order of a series' rounds, its year left out of the series$b$);
end $edit$;

-- one change of an award's state: the row, its receipt, and both feeds
create function security.scholarship_round_change_v1(p_id uuid, p_action text, p_set jsonb, p_reason text, p_detail jsonb)
returns bigint
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2325: sets the publication state and the dates that p_set holds, with one receipt; anything not taken as asked raises
declare s scholarship.scholarships; v_after jsonb; v_event bigint; k text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into s from scholarship.scholarships x where x.id = p_id for update;
  update scholarship.scholarships x set publication_status = coalesce(p_set->>'publication_status', x.publication_status),
         application_open_date = case when p_set ? 'application_open_date' then (p_set->>'application_open_date')::date else x.application_open_date end,
         application_open_precision = case when p_set ? 'application_open_precision' then p_set->>'application_open_precision' else x.application_open_precision end,
         application_close_date = case when p_set ? 'application_close_date' then (p_set->>'application_close_date')::date else x.application_close_date end,
         application_close_precision = case when p_set ? 'application_close_precision' then p_set->>'application_close_precision' else x.application_close_precision end, updated_at = now()
   where x.id = p_id returning to_jsonb(x) into v_after;
  if v_after is null then raise exception 'around:HELD_BY_ANOTHER_OWNER'; end if;
  for k in select jsonb_object_keys(p_set) loop
    if v_after->>k is distinct from p_set->>k then raise exception 'around:MANUAL_LOCK: % stays %', k, coalesce(v_after->>k, 'empty'); end if;
  end loop;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('scholarships', p_action, p_id::text, jsonb_build_object('contract', 'scholarship_round_v1', 'table', 'scholarship.scholarships', 'row_id', p_id, 'provider_id', s.provider_id, 'name', s.name,
            'before', (select jsonb_object_agg(z, to_jsonb(s)->z) from jsonb_object_keys(p_set) z), 'after', p_set, 'close_date', s.application_close_date, 'reason', p_reason, 'reversible', true,
            'reverse', 'security.scholarship_round_put_back_v1(array[<receipt id>], <reason>, <actor>)', 'decision', 'COORD-S1 release 522 section 3 (Scholarship-SeriesAcrossYears)') || coalesce(p_detail, '{}'::jsonb), auth.uid())
  returning id into v_event;
  if p_set->>'publication_status' is distinct from s.publication_status and p_set ? 'publication_status' then
    insert into pipeline.scholarship_publication_batches (kind, approval_ref, scholarship_ids) values (case when p_set->>'publication_status' = 'published' then 'publish' else 'withdraw' end, 'named round (s2325), receipt ' || v_event, array[p_id]);
  end if;
  return v_event;
end $function$;
comment on function security.scholarship_round_change_v1(uuid, text, jsonb, text, jsonb) is 'CF-247 s2325: one change of an award''s publication state or dates with its receipt; used by the named close and next-round routes; service only.';

-- both feeds read back: raises when an award that is off still shows, or one that is on does not
create function security.scholarship_feeds_agree_v1(p_id uuid, p_shown boolean)
returns void
language plpgsql security definer set search_path to ''
as $function$
declare v_key text; v_courses uuid[]; v jsonb; v_max integer := greatest(1, security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)::integer);
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select s.stable_key into v_key from scholarship.scholarships s where s.id = p_id;
  v_courses := array(select m.course_id from scholarship.course_mappings m where m.scholarship_id = p_id and m.mapping_state = 'mapped' order by m.course_id);
  -- the course pages: at once for as many as one call takes, the rest by the queue that runs every minute
  if cardinality(v_courses) > v_max then perform search.course_refresh_request_v1(v_courses, 'scholarship round (s2325)');
  elsif cardinality(v_courses) > 0 then perform security.gdam_publish_v1(v_courses, 'courses', 'scholarships'); end if;
  begin v := public.website_v3_scholarship(v_key); exception when others then raise exception 'around:CONSUMER_MISMATCH: the website feed gives an error'; end;
  if (jsonb_typeof(v->'item') is not distinct from 'object') is distinct from p_shown then raise exception 'around:CONSUMER_MISMATCH: the website feed % the award', case when p_shown then 'does not show' else 'still shows' end; end if;
  if not p_shown and exists (select 1 from public.zoho_v3_scholarships_top(v_courses[1:v_max]) z where z.top @> jsonb_build_array(jsonb_build_object('scholarship_id', v_key))) then
    raise exception 'around:CONSUMER_MISMATCH: the zoho feed still shows the award'; end if;
end $function$;
comment on function security.scholarship_feeds_agree_v1(uuid, boolean) is 'CF-247 s2325: refreshes an award''s courses and reads both feeds back; raises when the award shows although it is off, or does not although it is on; service only.';

-- (2)
create function security.scholarship_close_named_v1(p_ids uuid[], p_reason text, p_preview boolean default true, p_approved_ref text default null)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2325: takes the named awards off that have closed; every id gets one outcome
declare
  v_reason text := left(btrim(coalesce(p_reason, '')), 400); v_ref text := nullif(btrim(coalesce(p_approved_ref, '')), ''); v_max integer := greatest(1, security.pipeline_num_v1('govern.withdraw_max_rows', 20)::integer);  -- fixed: room for the reason in the receipts
  v_id uuid; s scholarship.scholarships; pg record; v_why text; v_event bigint; v_msg text; v_rows jsonb := '[]'::jsonb; v_counts jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_ids), 0) = 0 then raise exception 'INVALID_INPUT: name the awards' using errcode = '22023'; end if;
  if (select count(distinct z) from unnest(p_ids) z) > v_max and v_ref is null then raise exception 'INVALID_INPUT: more than % awards (govern.withdraw_max_rows); a recorded approval reference is required', v_max using errcode = '22023'; end if;
  for v_id in select distinct z from unnest(p_ids) z where z is not null order by z loop
    s := null; v_event := null; v_msg := null;
    begin  -- each award stands alone
      select * into s from scholarship.scholarships x where x.id = v_id for update;
      select sp.read_at, sp.read_status, case when jsonb_typeof(sp.facts #> '{dates,close}') = 'object' then sp.facts #> '{dates,close}' end cl into pg from pipeline.scholarship_pages sp where sp.scholarship_id = v_id limit 1;
      v_why := case
        when s.id is null then 'UNKNOWN_AWARD'
        when s.publication_status is distinct from 'published' then 'NOT_SHOWN'
        when s.application_close_date is null then 'NO_CLOSING_DATE'
        when not security.scholarship_closed_v1(s.application_close_date, s.application_close_precision) then 'NOT_CLOSED'
        when exists (select 1 from scholarship.award_details a where a.scholarship_id = v_id and a.application_rolling) then 'ROLLING'
        when exists (select 1 from scholarship.application_windows w where w.scholarship_id = v_id and w.closes_at >= now() and w.status not in ('closed', 'cancelled')) then 'OPEN_ROUND_ON_RECORD'
        when pg.read_status = 'read' and pg.cl is not null and coalesce((pg.cl->>'date')::date, ((pg.cl->>'month') || '-01')::date) > s.application_close_date
             and not security.scholarship_closed_v1(coalesce((pg.cl->>'date')::date, ((pg.cl->>'month') || '-01')::date), coalesce(pg.cl->>'precision', 'day')) then 'LATER_ROUND_ON_PAGE' end;
      if v_why is null and p_preview then v_why := 'WOULD_CLOSE'; end if;
      if v_why is null then
        v_event := security.scholarship_round_change_v1(v_id, 'scholarship_closed', jsonb_build_object('publication_status', 'withdrawn'), v_reason, jsonb_strip_nulls(jsonb_build_object('approved_ref', v_ref, 'evidence_id', s.evidence_id)));
        perform security.scholarship_feeds_agree_v1(v_id, false);
        v_why := 'CLOSED';
      end if;
    exception when others then
      get stacked diagnostics v_msg = message_text;
      v_why := case when v_msg like 'around:%' then split_part(v_msg, ':', 2) else 'WRITE_REFUSED' end; v_event := null;
    end;
    v_rows := v_rows || jsonb_strip_nulls(jsonb_build_object('scholarship_id', v_id, 'provider_id', s.provider_id, 'name', s.name, 'close_date', s.application_close_date, 'outcome', v_why, 'receipt_id', v_event, 'detail', left(v_msg, 300)));  -- fixed: display width of a refusal message
  end loop;
  select coalesce(jsonb_object_agg(z.o, z.n), '{}'::jsonb) into v_counts from (select x.value->>'outcome' o, count(*) n from jsonb_array_elements(v_rows) x group by 1) z;
  return jsonb_build_object('route', 'security.scholarship_close_named_v1', 'preview', p_preview, 'counts', v_counts, 'closed', coalesce((v_counts->>'CLOSED')::integer, 0), 'rows', v_rows);
end $function$;
comment on function security.scholarship_close_named_v1(uuid[], text, boolean, text) is 'CF-247 s2325: takes the named awards off that have closed, one receipt each, both feeds read back; every other id is held by name; a preview unless asked to write; service only.';

-- (3)
create function security.scholarship_next_round_v1(p_ids uuid[], p_reason text, p_preview boolean default true)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2325: for each named award the round of its series that is to show takes the place; the same round again writes nothing, and a round that fails changes nothing
declare
  v_reason text := left(btrim(coalesce(p_reason, '')), 400); v_max integer := greatest(1, security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)::integer);  -- fixed: room for the reason in the receipts
  v_id uuid; s scholarship.scholarships; a scholarship.scholarships; b scholarship.scholarships; pg record; v_close date; v_prec text; v_first uuid; v_series text; v_closed boolean; v_others uuid[]; v_other uuid; v_missing text[]; v_why text; v_msg text;
  v_receipts jsonb; v_rows jsonb := '[]'::jsonb; v_counts jsonb; v_set jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_ids), 0) = 0 then raise exception 'INVALID_INPUT: name the awards' using errcode = '22023'; end if;
  if cardinality(p_ids) > v_max then raise exception 'INVALID_INPUT: % awards named; at most % in one call (admit_now.entry_courses_per_call)', cardinality(p_ids), v_max using errcode = '22023'; end if;
  for v_id in select distinct z from unnest(p_ids) z where z is not null order by z loop
    s := null; a := null; b := null; v_receipts := '[]'::jsonb; v_msg := null; v_why := null; v_missing := null; v_first := null; v_others := null; v_series := null; v_close := null;
    begin  -- each award stands alone, all of its changes in one step
      select * into s from scholarship.scholarships x where x.id = v_id;
      if s.id is null or s.lifecycle_status <> 'active' then raise exception 'around:NOT_AN_ACTIVE_AWARD'; end if;
      if s.publication_status not in ('published', 'withdrawn') then raise exception 'around:NEVER_SHOWN'; end if;  -- no place to take
      perform pg_advisory_xact_lock(hashtextextended('scholarship_series:' || s.provider_id::text, 0));
      -- a later round on the award's own page: the same record, through the page writer that exists; the round before stays in its history
      select sp.read_status, sp.evidence_id, sp.facts, case when jsonb_typeof(sp.facts #> '{dates,close}') = 'object' then sp.facts #> '{dates,close}' end cl into pg from pipeline.scholarship_pages sp where sp.scholarship_id = v_id limit 1;
      v_close := coalesce((pg.cl->>'date')::date, (((pg.cl->>'month') || '-01')::date + interval '1 month' - interval '1 day')::date); v_prec := coalesce(pg.cl->>'precision', 'day');
      if pg.read_status = 'read' and v_close > s.application_close_date and not security.scholarship_closed_v1(v_close, v_prec) then
        if not exists (select 1 from scholarship.application_windows w where w.scholarship_id = v_id and w.closes_at::date = s.application_close_date) then
          insert into scholarship.application_windows (scholarship_id, label, opens_at, closes_at, status, source_id, evidence_id, metadata)
          values (v_id, 'Round before', case when s.application_open_date <= s.application_close_date then s.application_open_date end, s.application_close_date, 'closed', s.source_id, s.evidence_id, jsonb_build_object('by', 'scholarship_next_round_v1 (s2325)'));
        end if;
        perform security.scholarship_sweep_apply_v1(v_id);
        select * into a from scholarship.scholarships x where x.id = v_id;
        if a.application_close_date is distinct from v_close then raise exception 'around:ROUND_NOT_WRITTEN: the closing date stays %', a.application_close_date; end if;
        v_set := jsonb_build_object('application_open_date', a.application_open_date, 'application_open_precision', a.application_open_precision, 'application_close_date', a.application_close_date, 'application_close_precision', a.application_close_precision);
        insert into pipeline.admin_control_events (area, action, target, detail, actor)
        values ('scholarships', 'scholarship_round_dates', v_id::text, jsonb_build_object('contract', 'scholarship_round_v1', 'table', 'scholarship.scholarships', 'row_id', v_id, 'provider_id', s.provider_id, 'name', s.name,
                  'before', (select jsonb_object_agg(z, to_jsonb(s)->z) from jsonb_object_keys(v_set) z), 'after', v_set, 'evidence_id', pg.evidence_id, 'quote', pg.cl->>'text', 'reason', v_reason, 'reversible', true,
                  'reverse', 'security.scholarship_round_put_back_v1(array[<receipt id>], <reason>, <actor>)', 'decision', 'COORD-S1 release 522 section 3 (Scholarship-SeriesAcrossYears)'), auth.uid())
        returning jsonb_build_array(jsonb_build_object('scholarship_id', v_id, 'change', 'next round on the same record', 'receipt_id', id)) into v_receipts;
      end if;
      -- the round of the series that is to show, and the others that show today
      select r.series into v_series from security.scholarship_rounds_v1(array[v_id]) r where r.scholarship_id = v_id;
      select r.scholarship_id, r.closed into v_first, v_closed from security.scholarship_rounds_v1(array[v_id]) r where r.provider_id = s.provider_id and r.series = v_series and r.rn = 1;
      if v_closed then raise exception 'around:NO_NEXT_ROUND'; end if;
      select * into b from scholarship.scholarships x where x.id = v_first;
      v_others := array(select r.scholarship_id from security.scholarship_rounds_v1(array[v_id]) r join scholarship.scholarships x on x.id = r.scholarship_id and x.publication_status = 'published'
                         where r.provider_id = s.provider_id and r.series = v_series and r.rn > 1 order by r.scholarship_id);
      if b.publication_status is distinct from 'published' then
        if security.scholarship_readmit_blocker_v1(v_first) = 'human_decision' or exists (select 1 from security.layer4_search_blocked_scholarships l where l.scholarship_id = v_first)
           or b.publication_status = 'withdrawn' and (select t.approval_ref not like 'auto-expire %' and t.approval_ref not like 'named round (s2325)%' from pipeline.scholarship_publication_batches t where v_first = any (t.scholarship_ids) and t.kind = 'withdraw' order by t.created_at desc limit 1) then
          raise exception 'around:TAKEN_OFF_BY_A_PERSON'; end if;
        select p.missing into v_missing from security.scholarship_publishability_for_v1(array[v_first]) p where p.scholarship_id = v_first;
        if cardinality(coalesce(v_missing, '{}'::text[])) > 0 then raise exception 'around:NOT_PUBLISHABLE: %', array_to_string(v_missing, '; '); end if;
      end if;
      if v_receipts = '[]'::jsonb and b.publication_status = 'published' and cardinality(v_others) = 0 then v_why := 'UNCHANGED';
      elsif p_preview then raise exception 'around:WOULD_SHOW_NEXT_ROUND';
      else
        foreach v_other in array v_others loop
          v_receipts := v_receipts || jsonb_build_object('scholarship_id', v_other, 'change', 'other round off', 'receipt_id', security.scholarship_round_change_v1(v_other, 'scholarship_round_off', jsonb_build_object('publication_status', 'withdrawn'), v_reason, jsonb_build_object('series', v_series, 'shown_instead', v_first)));
        end loop;
        if b.publication_status is distinct from 'published' then
          v_receipts := v_receipts || jsonb_build_object('scholarship_id', v_first, 'change', 'round shown', 'receipt_id', security.scholarship_round_change_v1(v_first, 'scholarship_round_shown', jsonb_build_object('publication_status', 'published'), v_reason, jsonb_build_object('series', v_series, 'takes_the_place_of', v_id)));
        end if;
        foreach v_other in array v_others loop perform security.scholarship_feeds_agree_v1(v_other, false); end loop;
        perform security.scholarship_feeds_agree_v1(v_first, true);
        v_why := 'NEXT_ROUND_SHOWN';
      end if;
    exception when others then
      get stacked diagnostics v_msg = message_text;
      v_why := case when v_msg like 'around:%' then split_part(v_msg, ':', 2) else 'WRITE_REFUSED' end; v_receipts := '[]'::jsonb; v_msg := nullif(v_msg, 'around:' || v_why);
    end;
    v_rows := v_rows || jsonb_strip_nulls(jsonb_build_object('scholarship_id', v_id, 'provider_id', s.provider_id, 'name', s.name, 'series', v_series, 'outcome', v_why, 'shown', b.id, 'shown_name', b.name, 'shown_closes', b.application_close_date,
                'others', case when cardinality(v_others) > 0 then to_jsonb(v_others) end, 'receipts', case when v_receipts <> '[]'::jsonb then v_receipts end, 'detail', left(v_msg, 300)));  -- fixed: display width of a refusal message
  end loop;
  select coalesce(jsonb_object_agg(z.o, z.n), '{}'::jsonb) into v_counts from (select x.value->>'outcome' o, count(*) n from jsonb_array_elements(v_rows) x group by 1) z;
  return jsonb_build_object('route', 'security.scholarship_next_round_v1', 'preview', p_preview, 'counts', v_counts, 'rows', v_rows);
end $function$;
comment on function security.scholarship_next_round_v1(uuid[], text, boolean) is 'CF-247 s2325: for named awards the next round takes the place, on the same record (a later round on its own page) or as the first round of its series, the others off; one step, a receipt for each change; the same round writes nothing, a failed one changes nothing; a preview unless asked to write; service only.';

-- (4)
create function security.scholarship_round_put_back_v1(p_receipt_ids bigint[], p_reason text, p_actor text)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2325: undoes a change by its receipt, newest first; the award must still be as that change left it
declare v_id bigint; e pipeline.admin_control_events; v_now jsonb; v_why text; v_event bigint; v_msg text; v_rows jsonb := '[]'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if length(btrim(coalesce(p_actor, ''))) < 2 then raise exception 'INVALID_INPUT: name who puts it back' using errcode = '22023'; end if;
  if coalesce(cardinality(p_receipt_ids), 0) = 0 then raise exception 'INVALID_INPUT: name the receipts' using errcode = '22023'; end if;
  for v_id in select distinct z from unnest(p_receipt_ids) z where z is not null order by z desc loop
    v_why := null; v_event := null; v_msg := null; e := null;
    begin
      select * into e from pipeline.admin_control_events x where x.id = v_id and x.area = 'scholarships' and x.detail->>'contract' = 'scholarship_round_v1' and x.action <> 'scholarship_round_put_back';
      if e.id is null then v_why := 'NOT_A_ROUND_RECEIPT';
      else
        select to_jsonb(s) into v_now from scholarship.scholarships s where s.id = e.target::uuid for update;
        if exists (select 1 from jsonb_each_text(e.detail->'after') z where v_now->>z.key is distinct from z.value) then v_why := 'CHANGED_SINCE';
        else
          v_event := security.scholarship_round_change_v1(e.target::uuid, 'scholarship_round_put_back', e.detail->'before', btrim(p_reason), jsonb_build_object('corrects_event', v_id, 'by', btrim(p_actor)));
          if e.detail->'before' ? 'publication_status' then perform security.scholarship_feeds_agree_v1(e.target::uuid, e.detail #>> '{before,publication_status}' = 'published'); end if;
        end if;
      end if;
    exception when others then get stacked diagnostics v_msg = message_text; v_why := case when v_msg like 'around:%' then split_part(v_msg, ':', 2) else 'WRITE_REFUSED' end; v_event := null; end;
    v_rows := v_rows || jsonb_strip_nulls(jsonb_build_object('receipt_id', v_id, 'scholarship_id', e.target, 'put_back', v_event is not null, 'event_id', v_event, 'why', v_why, 'detail', left(v_msg, 300)));  -- fixed: display width of a refusal message
  end loop;
  return jsonb_build_object('route', 'security.scholarship_round_put_back_v1', 'put_back', (select count(*) from jsonb_array_elements(v_rows) z where (z.value->>'put_back')::boolean), 'rows', v_rows);
end $function$;
comment on function security.scholarship_round_put_back_v1(bigint[], text, text) is 'CF-247 s2325: undoes a named close or a next-round change by its receipt (publication state and dates); refuses an award that changed since; service only.';

revoke all on function security.scholarship_series_v1(text), security.scholarship_rounds_v1(uuid[]), security.scholarship_round_change_v1(uuid, text, jsonb, text, jsonb), security.scholarship_feeds_agree_v1(uuid, boolean),
  security.scholarship_close_named_v1(uuid[], text, boolean, text), security.scholarship_next_round_v1(uuid[], text, boolean), security.scholarship_round_put_back_v1(bigint[], text, text) from public, anon, authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.scholarship_series_v1', 'L4 admit', 'Scholarships', 'The series of an award''s name without its year, and the year', 'active', '{}'::text[], 's2325', 'COORD-S1 release 522 section 3'),
  ('function', 'security.scholarship_rounds_v1', 'L4 admit', 'Scholarships', 'The rounds of each award series in order; the first is the one to show', 'active', '{}'::text[], 's2325', 'read by scholarship_publishability_for_v1'),
  ('function', 'security.scholarship_round_change_v1', 'L4 admit', 'Scholarships', 'One change of an award''s publication state or dates with its receipt', 'active', '{}'::text[], 's2325', 'COORD-S1 release 522 section 3'),
  ('function', 'security.scholarship_feeds_agree_v1', 'L4 admit', 'Scholarships', 'Both feeds read back after an award changed', 'active', '{}'::text[], 's2325', 'COORD-S1 release 522 section 3'),
  ('function', 'security.scholarship_close_named_v1', 'L4 admit', 'Scholarships', 'Closed awards off, by a named list of ids, one receipt each', 'active', '{}'::text[], 's2325', 'COORD-S1 release 522 section 3'),
  ('function', 'security.scholarship_next_round_v1', 'L4 admit', 'Scholarships', 'The next round of a named award takes its place', 'active', '{}'::text[], 's2325', 'COORD-S1 release 522 section 3'),
  ('function', 'security.scholarship_round_put_back_v1', 'L4 admit', 'Scholarships', 'Undoes a named close or next-round change by its receipt', 'active', '{}'::text[], 's2325', 'COORD-S1 release 522 section 3')
on conflict do nothing;

do $post$
declare v text;
begin
  foreach v in array string_to_array('security.scholarship_close_named_v1(uuid[],text,boolean,text) security.scholarship_next_round_v1(uuid[],text,boolean) security.scholarship_round_put_back_v1(bigint[],text,text) security.scholarship_round_change_v1(uuid,text,jsonb,text,jsonb)', ' ') loop
    if has_function_privilege('anon', v, 'execute') or has_function_privilege('authenticated', v, 'execute') then raise exception 's2325 read-back: % is open to a caller without the service role', v; end if;
  end loop;
  if (select count(*) from pg_proc p where p.oid = 'security.scholarship_publishability_for_v1(uuid[])'::regprocedure and p.prosrc like '%security.scholarship_rounds_v1(p_ids)%') <> 1 then raise exception 's2325 read-back: the publishing check does not read the rounds'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2325.cron') then raise exception 's2325 read-back: the active jobs changed'; end if;
end $post$;
