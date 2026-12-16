-- CF-247 s1966: Engine-TypedCandidateAdmission, part 1: the decision functions and the requested fields of a job. Nothing calls them yet: part 2 (the producer, the live
-- values, the three calls and the ledger reasons) switches them on for a named provider and field.
-- Authority: Programme Control #2983, COORD-S1 #2995 and #3085 (S1-Build integrates). Written offline by S2-Build-Reader; tests from S3-Release-QA #3036 and #3079.
-- 1. Five reader rule keys (no values): who a value is for, what an amount is for, what a date is for, which currency, and which words elsewhere on a page turn its values round. security.reader_rule_set_v1 refuses an unknown key, so no
--    provider's lists could be saved. The fee basis uses the two keys that exist (fees.basis_patterns, fees.period_patterns).
-- 2. security.typed_gate_v1(output, live): yes or the reasons, for each value of one reader result. It reads only its arguments, so proof, admission and replay ask the same question.
--    live is read from the database by the caller each time: provider_id, course_id, bound_course_id, evidence_id, evidence_role, sha256, url, variant, mapping_id, mapping_version,
--    mapping_digest, reader_build, target_year, audience, currency, fee_basis, evidence_roles and fee_bases (the
--    ones the platform accepts), campuses, campus_names (other spellings, optional), unstated_campus, stops. A missing one is a hold. write_only is all a writer may write.
-- 3. security.typed_fields_v1(output, live, fields): one row for each field asked for: admit, held, no_candidate or not_read. Each field stands alone.
-- 4. security.typed_job_outcomes_v1(intended, results, live, ...): the same for a whole job, from what was asked for and not from what came back, so an item with no callback or a failed
--    one is a recorded gap. pipeline.reader_job_manifests.requested_fields keeps what was asked for (null: an older job, which asks for nothing here).
-- 5. security.typed_settings_v1(...): the typed settings of one provider for one job, or why it is not ready. Rule lists never switch a provider on.
-- G1: no job. G2: no operational value. G3: no consumer object. No catalogue value; no row of any course is read or changed.
-- Replaces (part 2): security.reader_job_admit_fees_v1 (live md5 a77351dc4ba2c2c1865fe88c0617b5a1), security.reader_job_admit_intakes_v1 (live md5
--   681110f99dbbf59c3b139b5dc03e4aa5), public.svc_ondemand_submit_v1 (live md5 de82b196fc3e0d1f8cb33982fdc4336b): guarded text edits only.
-- Retires: nothing
set local lock_timeout = '2s';  -- fixed: each lock try for the added column waits at most this long

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('all', 'audience_patterns', 'Who a value is for', 'Entries "international=words" or "domestic=words" (PostgreSQL regular expressions, case ignored, \y for a word edge). Only a value proved international may be offered. Write the whole label, for example "international students".', 'regex_list', null, 1, 'patterns', 'typed-candidates.ts', true, 101, 'CF-247 s1966'),
  ('fees', 'fee_role_patterns', 'What an amount is for', 'Entries "name=words". Only the name tuition may be a course fee; any other name (a deposit, a domestic price) is a hold that says which. "neutral" names column headings that say nothing.', 'regex_list', null, 1, 'patterns', 'typed-candidates.ts', true, 102, 'CF-247 s1966'),
  ('intakes', 'date_role_patterns', 'What a date is for', 'Entries "name=words". Only the name commencement may date an intake; any other name (applications, orientation, an event) is a hold that says which. "neutral" names column headings that say nothing.', 'regex_list', null, 1, 'patterns', 'typed-candidates.ts', true, 103, 'CF-247 s1966'),
  ('fees', 'currency_patterns', 'Which currency an amount is in', 'Entries "CODE=words", the code in capitals, for example the dollar sign the university prints. No entry found, or two codes, is a hold.', 'regex_list', null, 1, 'patterns', 'typed-candidates.ts', true, 104, 'CF-247 s1966'),
  ('all', 'note_patterns', 'Words that turn values round', 'Entries "note=words" (PostgreSQL regular expressions, case ignored, \y for a word edge): words that, anywhere on a page outside a value''s own block, can say that its values no longer hold or are for someone else, for example a correction or a superseded notice. A page that prints one gives no direct proof. With no list nothing is direct proof.', 'regex_list', null, 1, 'patterns', 'typed-candidates.ts', true, 105, 'CF-247 s1966')
on conflict (field, rule_key) do nothing;

-- the manifests table is written by every reader submit: take its lock in short tries rather than one long wait (the 17 Dec dry run timed out once)
do $lock$
declare i int;
begin
  for i in 1 .. 20 loop  -- fixed: lock tries, each bounded by lock_timeout
    begin
      alter table pipeline.reader_job_manifests add column if not exists requested_fields jsonb;
      return;
    exception when lock_not_available then
      perform pg_sleep(0.5);  -- fixed: pause between lock tries
    end;
  end loop;
  raise exception 's1966: pipeline.reader_job_manifests stayed locked; nothing changed';
end $lock$;
comment on column pipeline.reader_job_manifests.requested_fields is 'CF-247 s1966: the typed fields the job was asked to read, as [{"job_id", "evidence_id", "variant", "provider_id", "course_id", "target_year", "fields": [...]}]; null for a job that asked for none. An outcome is owed for each.';

create or replace function security.typed_gate_v1(p_output jsonb, p_live jsonb)
returns table(field text, ordinal int, value text, ok boolean, reasons text[], write_only jsonb) language sql immutable set search_path = '' as $fn$
  with vals as (  -- w: what this one record allows a writer to write; a writer takes nothing from anywhere else
    select 'fees'::text f, 1 n, p_output->'fee'->>'amount' v, p_output->'fee' i where jsonb_typeof(p_output->'fee') = 'object'
    union all
    select 'intakes', i.ord::int, i.x->>'date', i.x from jsonb_array_elements(case when jsonb_typeof(p_output->'intakes') = 'array' then p_output->'intakes' else '[]'::jsonb end) with ordinality i(x, ord)
  ), recs as (
    select r.x from jsonb_array_elements(case when jsonb_typeof(p_output->'typed_candidates') = 'array' then p_output->'typed_candidates' else '[]'::jsonb end) r(x) where jsonb_typeof(r.x) = 'object'
  ), one as (
    select v.f, v.n, v.v, v.i, count(r.x) c, (array_agg(r.x))[1] x from vals v left join recs r on r.x->>'field' = v.f and r.x->>'ordinal' = v.n::text group by 1, 2, 3, 4
  ), pins(name, path, live) as (values
    ('provider', '{identity,provider_id}'::text[], 'provider_id'), ('evidence', '{evidence,evidence_id}', 'evidence_id'), ('source_hash', '{evidence,source_sha256}', 'sha256'), ('address', '{evidence,url}', 'url'),
    ('mapping', '{mapping,id}', 'mapping_id'), ('mapping_version', '{mapping,version}', 'mapping_version'), ('mapping_digest', '{mapping,digest}', 'mapping_digest'), ('reader_build', '{reader,build}', 'reader_build'),
    ('evidence_role', '{evidence,role}', 'evidence_role'), ('audience', '{audience}', 'audience'), ('target_year', '{target_year}', 'target_year'), ('observed_year', '{observed_year,value}', 'target_year')
  ), query as (  -- an address that gives one key two different values does not say which page it is
    select exists (select 1 from regexp_split_to_table(split_part(substring(coalesce(p_live->>'url', '') from '[?](.*)$'), '#', 1), '&') q(pair) where q.pair <> ''
                   group by lower(split_part(q.pair, '=', 1)) having count(distinct q.pair) > 1) twice
  ), why as (
    select o.*, array_remove(array[
        case when jsonb_typeof(p_output->'typed_candidates') is distinct from 'array' then 'typed_result_absent' when o.c = 0 then 'record_absent' when o.c > 1 then 'record_repeated' end,
        case when o.c = 1 and o.x->>'v' is distinct from 'typed-candidate-v1' then 'record_version' end,
        case when o.c = 1 and o.x->'proof'->'direct' is distinct from 'true'::jsonb then 'not_direct_proof' end,
        case when o.c = 1 and (o.x->'holds' is distinct from '[]'::jsonb or o.x->'missing' is distinct from '[]'::jsonb or o.x->>'disposition' is distinct from 'candidate') then 'record_held' end,
        case when o.c = 1 and (o.v is null or o.x->'value'->>(case o.f when 'fees' then 'amount' else 'date' end) is distinct from o.v) then 'value_differs' end,
        -- the envelope: a failed read, or a field the reader itself did not call read, gives no yes, whatever values it carries
        case when p_output->'ok' is distinct from 'true'::jsonb then 'result_not_ok' end,
        case when (case o.f when 'fees' then p_output->>'fee_status' else p_output->>'intake_status' end) is distinct from 'read' then 'field_not_read' end,
        case when (select q.twice from query q) then 'address_contradicts_itself' end,
        -- an equal role or basis is not enough: both must be ones the platform accepts (evidence_roles and fee_bases, read with the live values)
        case when not case when jsonb_typeof(p_live->'evidence_roles') = 'array' then p_live->'evidence_roles' ? coalesce(p_live->>'evidence_role', '') else false end then 'evidence_role_not_accepted' end,
        case when o.f = 'fees' and not case when jsonb_typeof(p_live->'fee_bases') = 'array' then p_live->'fee_bases' ? coalesce(p_live->>'fee_basis', '') else false end then 'fee_basis_not_accepted' end,
        case when o.c = 1 and o.x->>'audience' is distinct from 'international' then 'audience_not_international' end,
        case when o.c = 1 and coalesce(o.x#>>'{proof,audience}', '') not in ('own', 'heading', 'view') then 'audience_proof_not_direct' end,
        case when o.c = 1 and coalesce(o.x#>>'{proof,role}', '') not in ('line', 'column', 'official_calendar') then 'role_proof_not_direct' end,
        case when o.c = 1 and o.x#>'{proof,words}' is distinct from '[]'::jsonb then 'words_left_over' end,
        -- the course: the record need not name it, but the database must bind this evidence to exactly the course that is to be written
        case when nullif(p_live->>'course_id', '') is null or p_live->>'bound_course_id' is distinct from p_live->>'course_id' then 'course_not_bound' end,
        case when o.c = 1 and o.x#>>'{identity,course_id}' is not null and o.x#>>'{identity,course_id}' is distinct from p_live->>'course_id' then 'course_differs' end,
        -- the record cannot say which state of a page (a tab, a switch, a country choice) it was read in, so a captured variant is never proved by it
        case when not (p_live ? 'variant') or p_live->>'variant' is not null then 'variant_not_proved' end,
        case when o.c = 1 and o.f = 'fees' and o.x#>>'{value,fee_role}' is distinct from 'tuition' then 'fee_role_not_tuition' end,
        case when o.c = 1 and o.f = 'fees' and (nullif(p_live->>'currency', '') is null or o.x#>>'{value,currency}' is distinct from p_live->>'currency') then 'currency_differs' end,
        case when o.c = 1 and o.f = 'fees' and (nullif(p_live->>'fee_basis', '') is null or o.x#>>'{value,basis}' is distinct from p_live->>'fee_basis' or coalesce(p_output#>>'{fee,period}', p_output->>'fee_period') is distinct from p_live->>'fee_basis') then 'basis_differs' end,
        case when o.c = 1 and o.f = 'intakes' and o.x#>>'{value,date_role}' is distinct from 'commencement' then 'date_role_not_commencement' end,
        case when o.c = 1 and o.f = 'intakes' and (o.x#>>'{value,kind}' is distinct from o.i->>'kind' or o.x#>>'{value,period}' is distinct from o.i->>'period') then 'period_differs' end,
        case when o.c = 1 and o.f = 'intakes' and case o.x#>>'{value,campus_scope}'
            when 'unstated' then p_live->>'unstated_campus' is distinct from 'allow' or nullif(btrim(o.i->>'campus'), '') is not null
            when 'in_scope' then not named.ok
            when 'printed' then not named.ok
            else true end then 'campus_not_proved' end
      ], null)
      || coalesce((select array_agg('pin_' || p.name order by p.name) from pins p where o.c = 1 and (nullif(p_live->>p.live, '') is null or (o.x #>> p.path) is distinct from (p_live->>p.live))), '{}')
      || coalesce((select array_agg('live_' || s order by s) from jsonb_array_elements_text(case when jsonb_typeof(p_live->'stops') = 'array' then p_live->'stops' else '["stops_unknown"]'::jsonb end) s), '{}') w
    from one o cross join lateral (select case when jsonb_typeof(o.x#>'{value,campuses}') = 'array' and jsonb_typeof(p_live->'campuses') = 'array'
      then o.x#>'{value,campuses}' <@ (p_live->'campuses') and o.x#>'{value,campuses}' <> '[]'::jsonb
        -- a campus the reading itself names must be one the record names, word for word or through a spelling the live values name (campus_names: {"north campus": "North"}).
        -- A name found inside other words proves nothing ("Northwest", "South (not North)")
        and (nullif(btrim(o.i->>'campus'), '') is null or exists (select 1 from jsonb_array_elements_text(o.x#>'{value,campuses}') k where btrim(k) <> '' and lower(btrim(k)) in (lower(btrim(o.i->>'campus')), lower(btrim(p_live->'campus_names'->>lower(btrim(o.i->>'campus'))))))) else false end ok) named  -- a damaged list is never an error, only a hold
  )
  select f, n, v, cardinality(w) = 0, w, case when cardinality(w) = 0 then case f when 'fees' then jsonb_build_object('course_id', p_live->>'course_id', 'amount', x#>'{value,amount}', 'currency', x#>'{value,currency}', 'basis', x#>'{value,basis}', 'year', x->'target_year', 'audience', x->'audience', 'evidence_id', x#>'{evidence,evidence_id}')
    else jsonb_build_object('course_id', p_live->>'course_id', 'date', x#>'{value,date}', 'period', x#>'{value,period}', 'campuses', x#>'{value,campuses}', 'year', x->'target_year', 'audience', x->'audience', 'evidence_id', x#>'{evidence,evidence_id}') end end
  from why order by 1, 2
$fn$;
revoke all on function security.typed_gate_v1(jsonb, jsonb) from public, anon, authenticated;
comment on function security.typed_gate_v1(jsonb, jsonb) is 'CF-247 s1966: for each fee or intake value of one reader result, yes or the reasons for a hold, from the typed record and the live values the caller read. Pure: no table is read.';

create or replace function security.typed_fields_v1(p_output jsonb, p_live jsonb, p_fields text[])
returns table(field text, outcome text, go jsonb, held jsonb, reasons text[]) language sql immutable set search_path = '' as $fn$
  -- go: [{ordinal, value, write_only}], the gate's own rows: a writer takes write_only by its ordinal, never a value on its own (two periods can start on one day).
  -- held: [{ordinal, value, reasons}], every value or record that may not go on, also beside one that may: a good sibling never hides a refused one.
  with g as (select * from security.typed_gate_v1(p_output, p_live)), f as (select distinct x from unnest(p_fields) x where x is not null),
  rec as (select r.x from jsonb_array_elements(case when jsonb_typeof(p_output->'typed_candidates') = 'array' then p_output->'typed_candidates' else '[]'::jsonb end) r(x) where jsonb_typeof(r.x) = 'object'),
  damaged as (  -- a member that is no record of a fee or an intake with its place: a list with one in it never proves that a page has no value
    select count(*) > 0 yes from jsonb_array_elements(case when jsonb_typeof(p_output->'typed_candidates') = 'array' then p_output->'typed_candidates' else '[]'::jsonb end) r(x)
     where case when jsonb_typeof(r.x) = 'object' then coalesce(r.x->>'field', '') not in ('fees', 'intakes') or coalesce(r.x->>'ordinal', '') !~ '^[1-9][0-9]*$' else true end),
  alone as (  -- records with no value in the reading: what the reader refused (its holds say why), or a record that contradicts the reading
    select rec.x->>'field' f, rec.x->'ordinal' n, array(select h from jsonb_array_elements_text(case when jsonb_typeof(rec.x->'holds') = 'array' then rec.x->'holds' else '[]'::jsonb end) h order by 1) h
      from rec where not exists (select 1 from g where g.field = rec.x->>'field' and g.ordinal::text = rec.x->>'ordinal')),
  per as (
    select f.x, case when p_output->'ok' is distinct from 'true'::jsonb then null when f.x = 'fees' then nullif(p_output->>'fee_status', '') when f.x = 'intakes' then nullif(p_output->>'intake_status', '') end st,
      jsonb_typeof(p_output->'typed_candidates') is not distinct from 'array' typed,
      coalesce((select jsonb_agg(jsonb_build_object('ordinal', g.ordinal, 'value', g.value, 'write_only', g.write_only) order by g.ordinal) from g where g.field = f.x and g.ok), '[]'::jsonb) go,
      coalesce((select jsonb_agg(u.j order by u.n) from (
        select to_jsonb(g.ordinal)::text n, jsonb_build_object('ordinal', g.ordinal, 'value', g.value, 'reasons', g.reasons) j from g where g.field = f.x and not g.ok
        union all select a.n::text, jsonb_build_object('ordinal', a.n, 'value', null, 'reasons', case when cardinality(a.h) > 0 then a.h else array['record_without_value'] end) from alone a where a.f = f.x) u), '[]'::jsonb) held
      from f),
  stop as (select coalesce(array_agg('live_' || s order by s), '{}') w from jsonb_array_elements_text(case when jsonb_typeof(p_live->'stops') = 'array' then p_live->'stops' else '["stops_unknown"]'::jsonb end) s)
  select p.x, case when p.go <> '[]'::jsonb then 'admit' when p.held <> '[]'::jsonb then 'held' when p.st is null or not p.typed or (select d.yes from damaged d) or p.st in ('no_fee_pattern', 'no_intake_pattern', 'bad_pattern', 'read') then 'not_read' when p.st = 'no_match' then 'no_candidate' else 'held' end,
    p.go, p.held, array_remove(array[case when p.st is null then 'result_does_not_say' when p.st <> 'read' then case p.x when 'fees' then 'fee_' else 'intake_' end || p.st when p.go = '[]'::jsonb and p.held = '[]'::jsonb then 'read_without_a_value' end,
      case when p.st is not null and not p.typed then 'typed_result_absent' end, case when p.typed and (select d.yes from damaged d) then 'typed_record_damaged' end], null) || case when p.go = '[]'::jsonb then (select w from stop) else '{}'::text[] end
    from per p order by 1
$fn$;
revoke all on function security.typed_fields_v1(jsonb, jsonb, text[]) from public, anon, authenticated;
comment on function security.typed_fields_v1(jsonb, jsonb, text[]) is 'CF-247 s1966: one outcome for each field asked for (admit, held, no_candidate, not_read), from security.typed_gate_v1 and the reader''s own status. Pure.';

create or replace function security.typed_job_outcomes_v1(p_intended jsonb, p_results jsonb, p_live jsonb)
returns table(job_id text, evidence_id text, variant text, provider_id text, course_id text, target_year text, field text, outcome text, go jsonb, held jsonb, reasons text[]) language sql immutable set search_path = '' as $fn$
  -- p_intended: [{job_id, evidence_id, variant, provider_id, course_id, target_year, fields}] (requested_fields, with its job). p_results: [{job_id, evidence_id, status, error, output}] (pipeline.reader_job_item_results of this job).
  -- A result of another job, or of another attempt recorded under another job, is never this one's. An item that names no fields is one recorded gap, not nothing.
  -- p_live: [live], each naming its evidence_id, variant (null when the address alone names the page), provider_id, course_id and target_year. One page can serve several courses: each target is judged with its own live values, found by all of these.
  -- It starts from what was asked for: nothing asked for can disappear. Two results, or two sets of live values, say nothing certain.
  with want as (
    select distinct i.x->>'job_id' j, i.x->>'evidence_id' e, i.x->>'variant' v, i.x->>'provider_id' p, i.x->>'course_id' c, i.x->>'target_year' y, f.f from jsonb_array_elements(case when jsonb_typeof(p_intended) = 'array' then p_intended else '[null]'::jsonb end) i(x)  -- not a list: one recorded gap (target_not_named), never nothing
     left join lateral jsonb_array_elements_text(case when jsonb_typeof(i.x->'fields') = 'array' then i.x->'fields' else '[]'::jsonb end) f(f) on true
  ), got as (
    select w.*, r.n, r.x r, l.n ln, l.x l from want w
     cross join lateral (select count(*) n, (array_agg(q.x))[1] x from jsonb_array_elements(case when jsonb_typeof(p_results) = 'array' then p_results else '[]'::jsonb end) q(x) where q.x->>'evidence_id' = w.e and q.x->>'job_id' = w.j) r
     cross join lateral (select count(*) n, (array_agg(q.x))[1] x from jsonb_array_elements(case when jsonb_typeof(p_live) = 'array' then p_live else '[]'::jsonb end) q(x)
                          where q.x->>'evidence_id' = w.e and q.x->>'variant' is not distinct from w.v and q.x->>'provider_id' = w.p and q.x->>'course_id' = w.c and q.x->>'target_year' = w.y) l
  ), why as (
    select g.*, case when g.j is null or g.e is null or g.p is null or g.c is null or g.y is null then 'target_not_named' when g.f is null then 'fields_not_named' when g.f not in ('fees', 'intakes') then 'field_not_typed' when g.n = 0 then 'no_callback' when g.n > 1 then 'several_results'
                     when g.r->>'status' is distinct from 'ok' then 'callback_' || coalesce(nullif(g.r->>'status', ''), 'without_status') when g.ln = 0 then 'live_absent' when g.ln > 1 then 'live_ambiguous' end w from got g
  )
  select y.j, y.e, y.v, y.p, y.c, y.y, y.f, coalesce(t.outcome, case when y.w in ('live_absent', 'live_ambiguous') then 'held' else 'not_read' end), coalesce(t.go, '[]'::jsonb), coalesce(t.held, '[]'::jsonb), coalesce(t.reasons, array[y.w])
    from why y left join lateral (select x.* from security.typed_fields_v1(y.r->'output', y.l, array[y.f]) x where y.w is null) t on true
   order by 1, 2, 3, 4, 5, 6, 7
$fn$;
revoke all on function security.typed_job_outcomes_v1(jsonb, jsonb, jsonb) from public, anon, authenticated;
comment on function security.typed_job_outcomes_v1(jsonb, jsonb, jsonb) is 'CF-247 s1966: one outcome for every item and field a job was asked for, including an item with no callback (S3-Build-DataOps #3078). Pure.';

create or replace function security.typed_settings_v1(p_provider uuid, p_mapping_id text, p_version int, p_stored jsonb, p_mapping jsonb, p_evidence_role text, p_switched_on boolean)
returns jsonb language sql stable security definer set search_path = '' as $fn$
  with need(list, field, must) as (values ('audience_patterns', 'all', 'international'), ('fee_role_patterns', 'fees', 'tuition'), ('date_role_patterns', 'intakes', 'commencement'), ('currency_patterns', 'fees', null), ('note_patterns', 'all', 'note')),
  got as (select n.*, security.reader_rule_v1(p_provider, n.field, n.list, null) v,
            case when exists (select 1 from pipeline.reader_rules r where r.scope = 'provider' and r.provider_id = p_provider and r.field = n.field and r.rule_key = n.list and r.state = 'active') then 'provider'
                 when security.reader_rule_v1(p_provider, n.field, n.list, null) is distinct from security.reader_rule_v1(null, n.field, n.list, null) then 'mapping' else 'shared' end src from need n),
  entry as (select g.list, g.must, e.x, lower(btrim(split_part(e.x, '=', 1))) role, btrim(substr(e.x, strpos(e.x, '=') + 1)) pat
              from got g cross join lateral jsonb_array_elements_text(case when jsonb_typeof(g.v) = 'array' then g.v else '[]'::jsonb end) e(x)),
  stop(why) as (
    select 'this university and field are not switched on' where p_switched_on is distinct from true
    union all select g.list || ' is a shared list, not the university''s own' from got g where g.list = 'audience_patterns' and g.src = 'shared' and g.v is not null
    union all select 'no meaning list is the university''s own' where not exists (select 1 from got g where g.list in ('fee_role_patterns', 'date_role_patterns') and g.src <> 'shared') and exists (select 1 from got g where g.list in ('fee_role_patterns', 'date_role_patterns') and g.v is not null)
    union all select g.list || ' has no entry' from got g where not exists (select 1 from entry e where e.list = g.list)
    union all select e.list || ' entry is not name=words: ' || e.x from entry e where strpos(e.x, '=') < 2 or e.role !~ '^[a-z][a-z_]*$' or e.pat = ''
    union all select g.list || ' does not name ' || g.must from got g where g.must is not null and exists (select 1 from entry e where e.list = g.list) and not exists (select 1 from entry e where e.list = g.list and e.role = g.must)
    union all select e.list || ' uses \b, which is not a word edge here (use \y): ' || e.x from entry e where replace(e.pat, '\\', '') ~ '\\b'
    union all select 'the mapping sent is not the stored version' where p_mapping is null or p_stored is null or p_mapping is distinct from p_stored
    union all select 'the mapping or the page''s role is not named' where p_mapping_id is null or p_version is null or coalesce(btrim(p_evidence_role), '') = ''
  )
  select jsonb_build_object('ready', not exists (select 1 from stop), 'reasons', coalesce((select jsonb_agg(s.why order by s.why) from stop s), '[]'::jsonb),
    'sources', (select jsonb_object_agg(g.list, g.src) from got g),
    'settings', case when not exists (select 1 from stop) then jsonb_build_object('rules', (select jsonb_object_agg(g.list, g.v) from got g) || jsonb_build_object('period_patterns',  -- the two fee basis rules the D74 fee proof already uses: no new key
        (select coalesce(jsonb_agg('annual=' || b.x), '[]'::jsonb) from jsonb_array_elements_text(coalesce(security.reader_rule_v1(p_provider, 'fees', 'basis_patterns', null), '[]'::jsonb)) b(x)) || coalesce(security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null), '[]'::jsonb),
        -- the platform's first-year wording (the first_year= entries of the global fees.period_patterns), beside the university's own lists and never replaced by them
        'first_year_patterns', (select coalesce(jsonb_agg(y.x), '[]'::jsonb) from jsonb_array_elements_text(coalesce(security.reader_rule_v1(null, 'fees', 'period_patterns', null), '[]'::jsonb)) y(x) where lower(btrim(split_part(y.x, '=', 1))) = 'first_year')),
      'context', jsonb_build_object('mapping_id', p_mapping_id, 'mapping_version', p_version, 'mapping_digest', encode(sha256(convert_to(p_stored::text, 'UTF8')), 'hex'), 'evidence_role', p_evidence_role)) end)
$fn$;
revoke all on function security.typed_settings_v1(uuid, text, int, jsonb, jsonb, text, boolean) from public, anon, authenticated;
comment on function security.typed_settings_v1(uuid, text, int, jsonb, jsonb, text, boolean) is 'CF-247 s1966: the typed settings (rules and context) of one provider for one job, or the reasons it is not ready. Never ready without p_switched_on.';

do $rb$
declare v text;
begin
  if (select count(*) from pipeline.reader_rule_keys k where k.change_ref = 'CF-247 s1966') <> 5 then raise exception 's1966 read-back: the five rule keys are not there'; end if;
  if exists (select from pipeline.reader_rules r where r.rule_key in ('audience_patterns', 'fee_role_patterns', 'date_role_patterns', 'currency_patterns', 'note_patterns')) then raise exception 's1966 read-back: a rule list already has a value'; end if;
  if exists (select from security.typed_gate_v1('{"ok": true, "fee_status": "read", "fee": {"amount": "1"}, "typed_candidates": []}', '{}') g where g.ok) then raise exception 's1966 read-back: a value with no record passed'; end if;
  select string_agg(o.outcome || ':' || o.reasons[1], ',' order by o.field) into v from security.typed_job_outcomes_v1('[{"job_id": "j", "evidence_id": "e", "provider_id": "p", "course_id": "c", "target_year": 1, "fields": ["fees", "intakes"]}]', '[]', '[]') o;
  if v is distinct from 'not_read:no_callback,not_read:no_callback' then raise exception 's1966 read-back: a missing callback is not a recorded gap (%)', v; end if;
end $rb$;

-- ===== Part 2, in the same migration (the live dry run rehearses each file on its own, so part 2 cannot stand apart from part 1) =====
-- CF-247 s1966: Engine-TypedCandidateAdmission, part 2: switch, live values, job wiring, per-field outcomes, and admission only through the existing writers.
-- Authority: Platform Admin 17 Dec 2026 07:32 (P0 rapid delivery, item 2: "Complete #2271 Part 2: typed field-level admission"); COORD-S1 #3354 §3 (the live
--   value sources); Programme Control #2983. Part 1 (20261217174100) holds the pure decision functions; this part reads the database for them.
-- 1. pipeline.typed_admission_switches: one row per university and field (fees, intakes). Nothing is switched on here; a switch is set live, with a
--    reason, by security.typed_switch_set_v1 (Platform Admin). With a switch off, every path below is exactly as before.
-- 2. security.typed_job_settings_v1: a fields_v1 submit carries settings.typed[provider] (rules and context, from security.typed_settings_v1) for a
--    switched-on university whose mapping sent is its stored version and whose pages share one evidence role; the manifest records requested_fields.
-- 3. security.typed_live_v1: the live values of one target, read each time from (COORD-S1 #3354 §3):
--      evidence   pipeline.evidence_artifacts, the current row (valid_to null, not superseded); role = evidence_type; identity = content_hash, source_url;
--                 no current row: the target is not read (evidence_not_current);
--      fee basis  catalogue.course_fees.basis / load_basis of the course's own live international fee, classified only by the active fees.basis_patterns
--                 (the year family) and fees.period_patterns (name=words) rows, named as the reading names the same family; no match: no basis (held);
--      currency   catalogue.course_fees.currency_code of that row;
--      campus     catalogue.course_campuses (campus with evidence); a reading with no campus is written with none; nothing is inferred;
--      identity   GOLD2: the page bound to the course, and the reading names it by CRICOS code, else by the exact unique title; else not bound;
--      mapping    the manifest's mapping version, its digest from the stored version row; reader build: the item's build when it is a confirmed build;
--      accepted   evidence roles: setting typed.evidence_roles; fee bases: the year family and the period names of the rules above.
-- 4. security.typed_job_record_v1: one outcome row per requested target and field (admit, held, no_candidate, not_read) in pipeline.typed_field_outcomes,
--    from security.typed_job_outcomes_v1; an item with no callback is a recorded gap. Idempotent per job.
-- 5. The existing writers (security.reader_job_admit_fees_v1 to security.native_fee_admit_v1; security.reader_job_admit_intakes_v1) record the job first
--    and, for a switched-on university and field only, take a value only when its typed outcome is admit with that ordinal and value. Locks, the fence,
--    approved sources, pauses, unchanged replay and read-back stay with the writers. A held value beside a good one never stops the good one.
-- G1: no job. G2: typed.evidence_roles is a setting. G3: no consumer object. No catalogue value; no course row is changed by this migration.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
 ('pipeline', 'typed.evidence_roles', 'Typed admission: evidence roles accepted',
  'The stored evidence types (pipeline.evidence_artifacts.evidence_type) whose pages may give a typed value. A page of another type is held (evidence_role_not_accepted).',
  'list', '["provider_course_page_text", "source_snapshot"]'::jsonb, null, null, 'evidence types', 4081, 'D74 checks', 'security.typed_live_v1 (s1966 part 2)',
  'CF-247 s1966 part 2 (Platform Admin 17 Dec 2026 07:32): the two course-page evidence types fields_v1 reads')
on conflict (toolset_key, key) do nothing;

create table if not exists pipeline.typed_admission_switches (
  provider_id uuid not null,
  field text not null check (field in ('fees', 'intakes')),
  switched_on boolean not null default false,
  reason text not null,
  set_by text not null,
  set_at timestamptz not null default now(),
  primary key (provider_id, field)
);
comment on table pipeline.typed_admission_switches is 'CF-247 s1966 part 2: which university and field admit only through the typed gate (security.typed_gate_v1). Set live by security.typed_switch_set_v1 with a reason; rule lists never switch one on.';

create table if not exists pipeline.typed_field_outcomes (
  id bigint generated always as identity primary key,
  job_id uuid not null,
  evidence_id text,
  variant text,
  provider_id text,
  course_id text,
  target_year text,
  field text,
  outcome text not null,
  go jsonb not null default '[]'::jsonb,
  held jsonb not null default '[]'::jsonb,
  reasons text[] not null default '{}',
  recorded_at timestamptz not null default now()
);
comment on table pipeline.typed_field_outcomes is 'CF-247 s1966 part 2: one recorded outcome (admit, held, no_candidate, not_read) per requested target and field of a typed reader job, with the values that may go and every held value with its reasons.';
create unique index if not exists typed_field_outcomes_one on pipeline.typed_field_outcomes (job_id, coalesce(evidence_id, ''), coalesce(variant, ''), coalesce(course_id, ''), coalesce(field, ''));
create index if not exists typed_field_outcomes_recorded on pipeline.typed_field_outcomes (recorded_at);

create or replace function security.typed_switch_set_v1(p_provider uuid, p_field text, p_on boolean, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $f$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if p_provider is null or p_field not in ('fees', 'intakes') or p_on is null then raise exception 'INVALID_INPUT: a university, fees or intakes, and on or off are required' using errcode = '22023'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  insert into pipeline.typed_admission_switches (provider_id, field, switched_on, reason, set_by)
  values (p_provider, p_field, p_on, p_reason, coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user))
  on conflict (provider_id, field) do update set switched_on = excluded.switched_on, reason = excluded.reason, set_by = excluded.set_by, set_at = now();
  return jsonb_build_object('provider_id', p_provider, 'field', p_field, 'switched_on', p_on);
end $f$;
revoke all on function security.typed_switch_set_v1(uuid, text, boolean, text) from public, anon, authenticated;
comment on function security.typed_switch_set_v1(uuid, text, boolean, text) is 'CF-247 s1966 part 2: switch typed admission on or off for one university and field, with a reason (Platform Admin or the service).';

create or replace function security.typed_fields_on_v1(p_provider uuid)
returns text[] language sql stable security definer set search_path = '' as $f$
  select coalesce(array_agg(s.field order by s.field), '{}') from pipeline.typed_admission_switches s where s.provider_id = p_provider and s.switched_on
$f$;
revoke all on function security.typed_fields_on_v1(uuid) from public, anon, authenticated;
comment on function security.typed_fields_on_v1(uuid) is 'CF-247 s1966 part 2: the fields switched on for typed admission at one university.';

-- the typed settings of a fields_v1 submit: settings.typed[provider] for each switched-on university that is ready (security.typed_settings_v1)
create or replace function security.typed_job_settings_v1(p_ids uuid[], p_settings jsonb)
returns jsonb language sql stable security definer set search_path = '' as $f$
  with ev as (
    select pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) pid, e.evidence_type from pipeline.evidence_artifacts e where e.id = any (p_ids)
  ), prov as (
    select ev.pid, array_agg(distinct ev.evidence_type) roles from ev where ev.pid is not null and cardinality(security.typed_fields_on_v1(ev.pid)) > 0 group by ev.pid
  ), s as (
    select p.pid, security.typed_settings_v1(p.pid, p.pid::text, v.version, v.mapping, coalesce(p_settings->'mappings'->(p.pid::text), p_settings->'mapping'),
             case when cardinality(p.roles) = 1 then p.roles[1] end, true) t
      from prov p
      left join lateral (select x.version, x.mapping from pipeline.uni_adapter_mapping_versions x
                          where x.provider_id = p.pid and x.mapping = coalesce(p_settings->'mappings'->(p.pid::text), p_settings->'mapping')
                          order by x.version desc limit 1) v on true
  )
  select case when exists (select 1 from s where (s.t->>'ready')::boolean) then
    jsonb_build_object('typed', (select jsonb_object_agg(s.pid::text, s.t->'settings') from s where (s.t->>'ready')::boolean)) else '{}'::jsonb end
$f$;
revoke all on function security.typed_job_settings_v1(uuid[], jsonb) from public, anon, authenticated;
comment on function security.typed_job_settings_v1(uuid[], jsonb) is 'CF-247 s1966 part 2: settings.typed of a fields_v1 job, for each switched-on university whose typed settings are ready; empty otherwise.';

-- the requested fields of one job: one entry per page and course bound to it, for a university the job carries typed settings for
create or replace function security.typed_requested_fields_v1(p_job uuid, p_ids uuid[], p_settings jsonb, p_year int)
returns jsonb language sql stable security definer set search_path = '' as $f$
  select jsonb_agg(jsonb_build_object('job_id', p_job, 'evidence_id', e.id, 'variant', e.metadata->>'variant', 'provider_id', x.pid, 'course_id', g.course_id,
           'target_year', p_year, 'fields', to_jsonb(security.typed_fields_on_v1(x.pid))) order by e.id, g.course_id)
    from pipeline.evidence_artifacts e
    cross join lateral (select pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) pid) x
    join pipeline.coverage_course_pages g on g.evidence_id = e.id and g.status = 'bound'
   where e.id = any (p_ids) and jsonb_typeof(p_settings->'typed') = 'object' and p_settings->'typed' ? (x.pid::text)
     and cardinality(security.typed_fields_on_v1(x.pid)) > 0
$f$;
revoke all on function security.typed_requested_fields_v1(uuid, uuid[], jsonb, int) from public, anon, authenticated;
comment on function security.typed_requested_fields_v1(uuid, uuid[], jsonb, int) is 'CF-247 s1966 part 2: reader_job_manifests.requested_fields of a typed job (null when it carries no typed settings).';

-- the live values of one target (COORD-S1 #3354 §3), read from the database each time
create or replace function security.typed_live_v1(p_job uuid, p_target jsonb, p_output jsonb, p_build text)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
declare v_ev uuid := case when p_target->>'evidence_id' ~ '^[0-9a-f-]{36}$' then (p_target->>'evidence_id')::uuid end;
        v_course uuid := case when p_target->>'course_id' ~ '^[0-9a-f-]{36}$' then (p_target->>'course_id')::uuid end;
        v_prov uuid := case when p_target->>'provider_id' ~ '^[0-9a-f-]{36}$' then (p_target->>'provider_id')::uuid end;
        e pipeline.evidence_artifacts%rowtype; c catalogue.courses%rowtype; f record; m record;
        v_stops text[] := '{}'; v_bound uuid; v_basis text; v_read text; v_bases jsonb; v_periods jsonb; v_text text; v_campuses jsonb;
begin
  select * into e from pipeline.evidence_artifacts x where x.id = v_ev and x.valid_to is null
     and not exists (select 1 from pipeline.evidence_artifacts y where y.supersedes_evidence_id = x.id);
  if e.id is null then v_stops := v_stops || 'evidence_not_current'::text; end if;
  if cardinality(security.typed_fields_on_v1(v_prov)) = 0 then v_stops := v_stops || 'switched_off'::text; end if;
  select * into c from catalogue.courses x where x.id = v_course and x.provider_id = v_prov;
  -- GOLD2: the page is bound to this course, and the reading names it by CRICOS code, else by its exact title when that title is unique at the university
  if c.id is not null and exists (select 1 from pipeline.coverage_course_pages g where g.evidence_id = v_ev and g.course_id = v_course and g.status = 'bound')
     and (nullif(btrim(p_output->>'cricos'), '') is not null and upper(btrim(p_output->>'cricos')) = upper(btrim(c.course_code))
          or nullif(btrim(p_output->>'cricos'), '') is null and nullif(btrim(p_output->>'title'), '') is not null
             and lower(btrim(p_output->>'title')) = lower(btrim(c.canonical_title))
             and (select count(*) from catalogue.courses z where z.provider_id = v_prov and lower(btrim(z.canonical_title)) = lower(btrim(c.canonical_title))) = 1) then
    v_bound := v_course;
  end if;
  -- the fee basis and currency of the course's own live international fee, classified only by the university's active basis and period rules
  select x.basis, x.load_basis, x.currency_code into f from catalogue.course_fees x
   where x.course_id = v_course and x.status = 'active' and x.audience = 'international'
   order by coalesce(x.fee_year::text = p_target->>'target_year', false) desc, x.fee_year desc nulls last, x.last_verified_at desc nulls last limit 1;
  v_bases := coalesce(security.reader_rule_v1(v_prov, 'fees', 'basis_patterns', null), '[]'::jsonb);
  v_periods := coalesce(security.reader_rule_v1(v_prov, 'fees', 'period_patterns', null), '[]'::jsonb);
  v_text := btrim(coalesce(f.basis, '') || ' ' || coalesce(f.load_basis, ''));
  if v_text <> '' then
    if exists (select 1 from jsonb_array_elements_text(v_bases) b where btrim(b) <> '' and v_text ~* b) then v_basis := 'annual';  -- the year family
    else
      select string_agg(distinct lower(btrim(split_part(p, '=', 1))), ',') into v_basis from jsonb_array_elements_text(v_periods) p
       where strpos(p, '=') > 1 and btrim(substr(p, strpos(p, '=') + 1)) <> '' and v_text ~* btrim(substr(p, strpos(p, '=') + 1));
      if v_basis like '%,%' then v_basis := null; end if;  -- two names: no basis
    end if;
  end if;
  -- the reading names its basis in its own words; one family (security.fee_basis_family_v1: year and annual) is one basis
  v_read := lower(btrim(coalesce(p_output#>>'{fee,period}', p_output->>'fee_period', '')));
  if v_basis is not null and v_read <> '' and security.fee_basis_family_v1(v_read) = security.fee_basis_family_v1(v_basis) then v_basis := v_read; end if;
  select coalesce(jsonb_agg(distinct cp.name), '[]'::jsonb) into v_campuses
    from catalogue.course_campuses k join catalogue.campuses cp on cp.id = k.campus_id
   where k.course_id = v_course and k.evidence_id is not null and nullif(btrim(cp.name), '') is not null;
  select x.mapping_version, x.mapping_digest into m from (
    select (mp->>'mapping_version')::int mapping_version, encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') mapping_digest
      from pipeline.reader_job_manifests mf cross join lateral jsonb_array_elements(mf.mappings) mp
      join pipeline.uni_adapter_mapping_versions v on v.provider_id = v_prov and v.version = (mp->>'mapping_version')::int
     where mf.job_id = p_job and mp->>'provider_id' = v_prov::text) x;
  return jsonb_build_object(
    'evidence_id', p_target->>'evidence_id', 'variant', p_target->>'variant', 'provider_id', p_target->>'provider_id', 'course_id', p_target->>'course_id',
    'target_year', p_target->>'target_year', 'bound_course_id', v_bound,
    'evidence_role', e.evidence_type, 'sha256', e.content_hash, 'url', e.source_url,
    'evidence_roles', coalesce(security.toolset_setting('pipeline', 'typed.evidence_roles'), '[]'::jsonb),
    'mapping_id', v_prov::text, 'mapping_version', m.mapping_version, 'mapping_digest', m.mapping_digest,
    'reader_build', case when exists (select 1 from pipeline.reader_build_confirmations b where b.build = p_build and b.superseded_at is null) then p_build end,
    'audience', 'international', 'currency', nullif(btrim(f.currency_code), ''), 'fee_basis', v_basis,
    'fee_bases', to_jsonb(array_remove(array['year', 'annual', v_basis] || array(select distinct lower(btrim(split_part(p, '=', 1))) from jsonb_array_elements_text(v_periods) p where strpos(p, '=') > 1), null)),
    'campuses', v_campuses, 'unstated_campus', 'allow', 'stops', to_jsonb(v_stops));
end $f$;
revoke all on function security.typed_live_v1(uuid, jsonb, jsonb, text) from public, anon, authenticated;
comment on function security.typed_live_v1(uuid, jsonb, jsonb, text) is 'CF-247 s1966 part 2: the live values one typed target is judged against (COORD-S1 #3354 §3), read from the database each time.';

-- one outcome per requested target and field; idempotent per job
create or replace function security.typed_job_record_v1(p_job uuid)
returns jsonb language plpgsql security definer set search_path = '' as $f$
declare v_want jsonb; v_res jsonb; v_live jsonb; n int;
begin
  select mf.requested_fields into v_want from pipeline.reader_job_manifests mf where mf.job_id = p_job;
  if v_want is null or jsonb_typeof(v_want) <> 'array' or jsonb_array_length(v_want) = 0 then return jsonb_build_object('typed', false); end if;
  if exists (select 1 from pipeline.typed_field_outcomes o where o.job_id = p_job) then return jsonb_build_object('typed', true, 'recorded', 'before'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('job_id', r.job_id, 'evidence_id', r.evidence_id, 'status', r.status, 'error', r.error, 'output', r.output)), '[]'::jsonb)
    into v_res from pipeline.reader_job_item_results r where r.job_id = p_job;
  select coalesce(jsonb_agg(security.typed_live_v1(p_job, w.x,
           (select r.output from pipeline.reader_job_item_results r where r.job_id = p_job and r.evidence_id::text = w.x->>'evidence_id' limit 1),
           (select r.reader_build from pipeline.reader_job_item_results r where r.job_id = p_job and r.evidence_id::text = w.x->>'evidence_id' limit 1))), '[]'::jsonb)
    into v_live from jsonb_array_elements(v_want) w(x);
  insert into pipeline.typed_field_outcomes (job_id, evidence_id, variant, provider_id, course_id, target_year, field, outcome, go, held, reasons)
  select p_job, o.evidence_id, o.variant, o.provider_id, o.course_id, o.target_year, o.field,
         case when o.outcome = 'held' and exists (select 1 from jsonb_array_elements(v_live) l where l->>'evidence_id' = o.evidence_id and l->>'course_id' = o.course_id
                                                    and l->'stops' ? 'evidence_not_current') then 'not_read' else o.outcome end,  -- COORD #3354 §3: no current artifact is not read
         o.go, o.held, o.reasons
    from security.typed_job_outcomes_v1(v_want, v_res, v_live) o
  on conflict do nothing;
  get diagnostics n = row_count;
  return jsonb_build_object('typed', true, 'recorded', n);
end $f$;
revoke all on function security.typed_job_record_v1(uuid) from public, anon, authenticated;
comment on function security.typed_job_record_v1(uuid) is 'CF-247 s1966 part 2: records one outcome per requested target and field of a typed job (security.typed_job_outcomes_v1), once.';

-- may an existing writer take this value? Always, for a university and field not switched on; else only a value the typed gate let go
create or replace function security.typed_allows_v1(p_job uuid, p_evidence uuid, p_course uuid, p_provider uuid, p_field text, p_ordinal int, p_value text)
returns boolean language sql stable security definer set search_path = '' as $f$
  select not (p_field = any (security.typed_fields_on_v1(p_provider)))
      or exists (select 1 from pipeline.typed_field_outcomes o cross join lateral jsonb_array_elements(o.go) g
                  where o.job_id = p_job and o.evidence_id = p_evidence::text and o.course_id = p_course::text and o.field = p_field and o.outcome = 'admit'
                    and (g->>'ordinal')::int = p_ordinal and g->>'value' is not distinct from p_value)
$f$;
revoke all on function security.typed_allows_v1(uuid, uuid, uuid, uuid, text, int, text) from public, anon, authenticated;
comment on function security.typed_allows_v1(uuid, uuid, uuid, uuid, text, int, text) is 'CF-247 s1966 part 2: true for a university and field not switched on; else only for a value whose typed outcome is admit with that ordinal and value.';

-- the three guarded edits
do $e$
declare d text; i int;
        rec constant text := $o$  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
$o$;
        fees_pairs text[][] := array[
  [rec, rec || $n$  perform security.typed_job_record_v1(p_job);  -- CF-247 s1966 part 2: the typed outcomes of the job, recorded once
$n$],
  [$o$and upper(r.output->>'cricos') = upper(c.course_code) and (r.output->'fee'->>'year') is not null;$o$,
   $n$and upper(r.output->>'cricos') = upper(c.course_code) and (r.output->'fee'->>'year') is not null
     and security.typed_allows_v1(p_job, r.evidence_id, g.course_id, c.provider_id, 'fees', 1, r.output->'fee'->>'amount');  -- CF-247 s1966 part 2$n$]];
        intake_pairs text[][] := array[
  [rec, rec || $n$  perform security.typed_job_record_v1(p_job);  -- CF-247 s1966 part 2: the typed outcomes of the job, recorded once
$n$],
  [$o$then res.output->'intakes' else '[]'::jsonb end) x(v)$o$, $n$then res.output->'intakes' else '[]'::jsonb end) with ordinality x(v, ord)$n$],
  [$o$     where res.job_id = p_job and res.status = 'ok' and res.output->>'intake_status' = 'read' and upper(res.output->>'cricos') = upper(c.course_code)
$o$, $o$     where res.job_id = p_job and res.status = 'ok' and res.output->>'intake_status' = 'read' and upper(res.output->>'cricos') = upper(c.course_code)
       and security.typed_allows_v1(p_job, res.evidence_id, g.course_id, c.provider_id, 'intakes', x.ord::int, x.v->>'date')  -- CF-247 s1966 part 2
$o$]];
        submit_pairs text[][] := array[
  [$o$      'proof_page_text', jsonb_build_object('max_chars', security.pipeline_num_v1('page_text.max_chars', 100000)::int));
  end if;
$o$, $n$      'proof_page_text', jsonb_build_object('max_chars', security.pipeline_num_v1('page_text.max_chars', 100000)::int));
    v_settings := v_settings || security.typed_job_settings_v1(v_ids, v_settings);  -- CF-247 s1966 part 2: switched-on universities only
  end if;
$n$],
  [$o$items, items_count, settings_json_sha256)$o$, $n$items, items_count, settings_json_sha256, requested_fields)$n$],
  [$o$           z.items, cardinality(v_chunk), encode(sha256(convert_to(v_settings::text, 'UTF8')), 'hex')
$o$, $n$           z.items, cardinality(v_chunk), encode(sha256(convert_to(v_settings::text, 'UTF8')), 'hex'),
           security.typed_requested_fields_v1(v_job, v_chunk, v_settings, v_year)  -- CF-247 s1966 part 2
$n$]];
begin
  if md5(pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure)) <> 'a77351dc4ba2c2c1865fe88c0617b5a1' then raise exception 's1966 part 2: reader_job_admit_fees_v1 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure)) <> '681110f99dbbf59c3b139b5dc03e4aa5' then raise exception 's1966 part 2: reader_job_admit_intakes_v1 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)) <> 'de82b196fc3e0d1f8cb33982fdc4336b' then raise exception 's1966 part 2: svc_ondemand_submit_v1 is not the reviewed body'; end if;
  d := replace(pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure), chr(13), '');
  for i in 1 .. array_length(fees_pairs, 1) loop
    if (length(d) - length(replace(d, fees_pairs[i][1], ''))) / length(fees_pairs[i][1]) <> 1 then raise exception 's1966 part 2: fees anchor % not found once', i; end if;
    d := replace(d, fees_pairs[i][1], fees_pairs[i][2]);
  end loop;
  execute d;
  d := replace(pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure), chr(13), '');
  for i in 1 .. array_length(intake_pairs, 1) loop
    if (length(d) - length(replace(d, intake_pairs[i][1], ''))) / length(intake_pairs[i][1]) <> 1 then raise exception 's1966 part 2: intakes anchor % not found once', i; end if;
    d := replace(d, intake_pairs[i][1], intake_pairs[i][2]);
  end loop;
  execute d;
  d := replace(pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure), chr(13), '');
  for i in 1 .. array_length(submit_pairs, 1) loop
    if (length(d) - length(replace(d, submit_pairs[i][1], ''))) / length(submit_pairs[i][1]) <> 1 then raise exception 's1966 part 2: submit anchor % not found once', i; end if;
    d := replace(d, submit_pairs[i][1], submit_pairs[i][2]);
  end loop;
  execute d;
end $e$;

do $rb$
begin
  if pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure) !~ 'typed_allows_v1\(p_job, r\.evidence_id' then raise exception 's1966 part 2 read-back: fees'; end if;
  if pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure) !~ 'with ordinality x\(v, ord\)' then raise exception 's1966 part 2 read-back: intakes'; end if;
  if pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure) !~ 'typed_requested_fields_v1' then raise exception 's1966 part 2 read-back: submit'; end if;
  if exists (select 1 from pipeline.typed_admission_switches where switched_on) then raise exception 's1966 part 2 read-back: a switch is on'; end if;
  if not security.typed_allows_v1(gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), 'fees', 1, '1') then raise exception 's1966 part 2 read-back: an unswitched university is refused'; end if;
end $rb$;
