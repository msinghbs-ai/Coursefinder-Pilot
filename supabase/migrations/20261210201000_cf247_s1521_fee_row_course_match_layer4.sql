-- CF-247 s1521 (S1-Build; Platform Admin decision 1 Dec 2026 22:21 AEDT: "Add a governed path routing exact title matches to Layer 4 for Platform
-- Admin approval, starting with the two 2026 Newcastle PhD exact matches (5d820c41 -> 039726G Clinical Pharmacology; 2d57ecaa -> 102244J Clinical
-- Psychology). Keep the 5 Otago rows on hold.").
-- security.fee_row_course_match_v1(row, course, reason) takes one AI fee-reader row the reader could not match (outcome no_course) and one course
-- and, only when the course is active, belongs to the row's provider and its title is exactly the row's qualification with its subject
-- ("Doctor of Philosophy (Clinical Pharmacology)"), and no fee hold, earlier ruling or pending fee item applies, raises the same Layer 4 item the
-- fee reader raises for a figure it does not admit (field provider_current_tuition_validation, the stored fee schedule as evidence, the row's quote,
-- amount, currency, year and basis). Nothing is admitted: the Platform Admin decides on Layer 4 Review through the existing decision path. The row
-- records the course and outcome review. The two Newcastle 2026 rows are routed here; the Otago rows stay as they are.
-- G1: no job. G2: no operational value. G3: not the consumer API; 75/48 checked. Locks and cron checked. Nothing dropped or deleted.
-- Replaces: nothing.
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the new function

create temp table s1521_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows,
       (select count(*) from pipeline.layer4_review_items where status in ('approved', 'edited_approved', 'rejected')) decided,
       (select count(*) from catalogue.course_fees) fees;

create or replace function security.fee_row_course_match_v1(p_row uuid, p_course uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path to ''
as $f$
-- CF-247 s1521: an unmatched fee-reader row and an exactly titled course of the same provider go to Layer 4; nothing is admitted here
declare r pipeline.fee_reader_rows%rowtype; f pipeline.provider_fact_sources%rowtype; c record; v_title text; v_want text; v_item uuid; v_ruled jsonb; v_hold text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required'; end if;
  select * into r from pipeline.fee_reader_rows where id = p_row for update;
  if r.id is null then raise exception 'INVALID_INPUT: no fee reader row %', p_row; end if;
  if r.outcome <> 'no_course' or r.course_id is not null then raise exception 'INVALID_INPUT: the row is not an unmatched row (outcome %)', r.outcome; end if;
  if r.yearly is null or r.yearly <= 0 then raise exception 'INVALID_INPUT: the row has no yearly figure'; end if;
  select co.id, co.provider_id, co.lifecycle_status, coalesce(nullif(co.display_title, ''), co.canonical_title) title into c from catalogue.courses co where co.id = p_course;
  if c.id is null or c.lifecycle_status <> 'active' then raise exception 'INVALID_INPUT: the course is not active'; end if;
  if c.provider_id <> r.provider_id then raise exception 'INVALID_INPUT: the course belongs to another provider'; end if;
  v_title := lower(regexp_replace(btrim(c.title), '\s+', ' ', 'g'));
  v_want := lower(regexp_replace(btrim(coalesce(r.qualification, '') || case when nullif(btrim(r.subject), '') is not null then ' (' || btrim(r.subject) || ')' else '' end), '\s+', ' ', 'g'));
  if v_title <> v_want then raise exception 'INVALID_INPUT: the title "%" is not exactly "%"', c.title, v_want; end if;
  v_hold := security.fee_reader_hold_v1(c.id);
  if v_hold is not null then raise exception 'INVALID_INPUT: a fee hold applies: %', v_hold; end if;
  v_ruled := security.fee_reader_decided_v1(c.id, r.yearly);
  if v_ruled is not null then raise exception 'INVALID_INPUT: a person already ruled on this figure (item %)', v_ruled->>'item'; end if;
  if exists (select 1 from pipeline.layer4_review_items l where l.entity_id = c.id and l.field_code = 'provider_current_tuition_validation' and l.status = 'pending') then
    raise exception 'INVALID_INPUT: a fee item for this course is already waiting in Layer 4';
  end if;
  select * into f from pipeline.provider_fact_sources where id = r.fact_source_id;
  if f.id is null or f.evidence_id is null then raise exception 'INVALID_INPUT: the row''s stored source is not held'; end if;
  insert into pipeline.layer4_review_items(entity_type, entity_id, field_code, evidence_id, before_value, proposed_value, layer2_state, layer3_state, status, escalation_reason, change_control_ref)
  values ('course', c.id, 'provider_current_tuition_validation', f.evidence_id, '{}'::jsonb,
          jsonb_build_object('amount', round(r.yearly, 2), 'currency_code', r.currency_code, 'basis', case when coalesce(r.yearly_basis, 'annual') = 'annual' then 'annual' else 'indicative_annual' end,
                             'audience', coalesce(r.audience, 'international'), 'fee_year', r.fee_year),
          jsonb_build_object('page', f.url, 'source', 'fee reader (s1521 exact title match)', 'quote', r.quote, 'fee_reader_row', r.id,
                             'note', 'The reader could not match this row; its qualification and subject are exactly this course''s title. ' || left(p_reason, 300)),
          '{}'::jsonb, 'pending', 'Fee reader: course matched by exact title, for a person to confirm (FEE-MATCH-01)', 'CF-CHG-20260915-247')
  returning id into v_item;
  update pipeline.fee_reader_rows set course_id = c.id, outcome = 'review',
         note = left(coalesce(note || '; ', '') || 's1521: exact title match to ' || c.title || ', Layer 4 item ' || v_item, 500)  -- fixed: the note's length
   where id = r.id;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('fees', 'fee_row_course_match', 'pipeline.fee_reader_rows',
          jsonb_build_object('row', r.id, 'course', c.id, 'title', c.title, 'layer4_item', v_item, 'amount', r.yearly, 'fee_year', r.fee_year, 'reason', left(p_reason, 300), 'change', 's1521'),
          security.system_actor_id());
  return jsonb_build_object('row', r.id, 'course', c.id, 'layer4_item', v_item);
end $f$;
comment on function security.fee_row_course_match_v1(uuid, uuid, text) is 'CF-247 s1521: routes an unmatched fee-reader row (no_course) to Layer 4 against one active course of the same provider whose title is exactly the row''s qualification and subject; checks fee holds, earlier rulings and pending items; admits nothing.';
revoke all on function security.fee_row_course_match_v1(uuid, uuid, text) from public, anon, authenticated;

do $r$
declare v_reason text := 'Platform Admin decision 1 Dec 2026 22:21 AEDT (FEE-MATCH-01): route the exact Newcastle 2026 PhD matches to Layer 4';
begin
  perform security.fee_row_course_match_v1((select id from pipeline.fee_reader_rows where id::text like '5d820c41-%'), (select id from catalogue.courses where course_code = '039726G'), v_reason);
  perform security.fee_row_course_match_v1((select id from pipeline.fee_reader_rows where id::text like '2d57ecaa-%'), (select id from catalogue.courses where course_code = '102244J'), v_reason);
end $r$;

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1521_before;
  if (select count(*) from pipeline.layer4_review_items where field_code = 'provider_current_tuition_validation' and status = 'pending'
        and layer2_state->>'source' = 'fee reader (s1521 exact title match)') <> 2 then raise exception 'post-check: the two Layer 4 items are not waiting'; end if;
  if exists (select 1 from pipeline.fee_reader_rows where (id::text like '3023ceef-%' or id::text like 'e2ee7f47-%' or id::text like 'c6314148-%' or id::text like '9194030d-%' or id::text like 'e5493934-%')
              and (outcome <> 'no_course' or course_id is not null)) then raise exception 'post-check: an Otago row changed'; end if;
  if (select count(*) from catalogue.course_fees) <> b.fees then raise exception 'post-check: a fee was written'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron rows changed'; end if;
  if (select count(*) from pipeline.layer4_review_items where status in ('approved', 'edited_approved', 'rejected')) <> b.decided then raise exception 'post-check: Layer 4 decisions changed'; end if;
end $post$;
