-- CF-247 s1460 (S2-Scholarship-Readers, band s1460-s1469; PC-20261130-1235-ALL-LANES, 30 Nov 2026 12:35 AEDT: "CA Toronto446191a2 CAD12500 per term vs100000-225000 total exact protected correction").
-- University of Toronto International Scholar Award (U of T Scarborough) 446191a2 is published with award_amount CAD 12,500, no maximum flag and no duration basis.
-- Its stored value text (evidence dbd5a94e, candidate 50903, extraction 83346; checked live 30 Nov 2026) is a table: total award value CAD 100,000 (20.0 credit program, 8 terms) or
-- CAD 125,000 (25.0 credit direct-entry program, 10 terms) at CAD 12,500 per eligible term, and CAD 180,000 (8 terms) or CAD 225,000 (10 terms) at CAD 22,500 per eligible term.
-- CAD 12,500 is therefore the per-term payment of the two lower tiers, not the award. The sibling award 4dbc95bd (UTM) already records "up to CAD 180,000 in total" as a maximum.
-- The correction follows that precedent and invents no value: award_amount becomes the largest stated total (CAD 225,000), award_value_is_maximum true, the duration basis program_duration,
-- and the four stated totals are kept as benefit tiers (amount = total, notes = terms and per-term payment). The value text is unchanged. It changes only from the exact wrong state
-- (a corrected award is skipped, any other state stops it); publication and lifecycle are checked unchanged; a manual lock on the award or its tiers stops it; savings are refreshed; one audit row.
-- No delete. G1: no job. G2: no operational value (award data from the stored page). G3: scholarship rows and a new tier table write, not the consumer API shape; 75/48, locks and active cron asserted.
-- Rehearsal: run rolled back on the live project (corrects 1 award and writes 4 tiers; the corrected-state skip is the exact-state guard). $0, no fetch, no AI.
-- Replaces: nothing.
-- Retires: nothing.
create temp table s1460_guard on commit drop as
select (select count(*) from cron.job where active) as cron_before, (select count(*) from pipeline.manual_locks) as locks_before;

do $e$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
end $e$;

set local lock_timeout = '5s';  -- fixed: lock wait for the row update

create temp table s1460_before on commit drop as
select s.id, s.lifecycle_status, s.publication_status, s.audience from scholarship.scholarships s where s.id = '446191a2-aef3-5e13-ab48-c812631ed6ac';

do $s1460$
declare
  v_id uuid := '446191a2-aef3-5e13-ab48-c812631ed6ac';
  v_s scholarship.scholarships%rowtype; n int; v_state text;
begin
  select * into v_s from scholarship.scholarships where id = v_id;
  if v_s.id is null then raise exception 's1460: the award 446191a2 does not exist; nothing changed'; end if;
  if v_s.lifecycle_status <> 'active' or v_s.publication_status <> 'published' then
    raise exception 's1460: the award is no longer active and published (% / %); stop and review', v_s.lifecycle_status, v_s.publication_status;
  end if;
  select count(*) into n from pipeline.manual_locks l
   where l.entity_id::text = v_id::text or l.entity_id::text in (select t.id::text from scholarship.award_tiers t where t.scholarship_id = v_id);
  if n > 0 then raise exception 's1460: % manual lock(s) on this award; nothing changed', n; end if;
  -- the exact wrong state: the stored text carries the four stated totals and the per-term payments the amount was read from
  if v_s.award_amount = 12500 and v_s.award_currency_code = 'CAD' and v_s.award_value_type = 'fixed_amount' and not v_s.award_value_is_maximum
     and v_s.award_value_text like '%$225,000 (25.0 credit direct-entry program) 10 $22,500%' then
    update scholarship.scholarships set award_amount = 225000, award_currency_code = 'CAD', award_value_type = 'fixed_amount', award_value_is_maximum = true,
      award_duration_basis = 'program_duration', updated_at = now()
     where id = v_id and award_amount = 12500 and not award_value_is_maximum;
    if not exists (select 1 from scholarship.award_tiers where scholarship_id = v_id) then
      insert into scholarship.award_tiers(scholarship_id, tier_code, label, amount, currency_code, basis, display_order, source_id, evidence_id, notes)
      values (v_id, 'published_award_1', 'CAD 100,000 in total (20.0 credit program)', 100000, 'CAD', 'program_duration', 1, v_s.source_id, v_s.evidence_id, '8 eligible terms at CAD 12,500 per term; U of T Scarborough scholarship eligibility and conditions page'),
             (v_id, 'published_award_2', 'CAD 125,000 in total (25.0 credit direct-entry program)', 125000, 'CAD', 'program_duration', 2, v_s.source_id, v_s.evidence_id, '10 eligible terms at CAD 12,500 per term; U of T Scarborough scholarship eligibility and conditions page'),
             (v_id, 'published_award_3', 'CAD 180,000 in total (20.0 credit program)', 180000, 'CAD', 'program_duration', 3, v_s.source_id, v_s.evidence_id, '8 eligible terms at CAD 22,500 per term; U of T Scarborough scholarship eligibility and conditions page'),
             (v_id, 'published_award_4', 'CAD 225,000 in total (25.0 credit direct-entry program)', 225000, 'CAD', 'program_duration', 4, v_s.source_id, v_s.evidence_id, '10 eligible terms at CAD 22,500 per term; U of T Scarborough scholarship eligibility and conditions page');
    end if;
    v_state := 'corrected';
  elsif v_s.award_amount = 225000 and v_s.award_value_is_maximum and (select count(*) from scholarship.award_tiers where scholarship_id = v_id and tier_code like 'published_award_%') = 4 then
    v_state := 'already_correct';
  else raise exception 's1460: unexpected state (award_amount %, maximum %, currency %)', v_s.award_amount, v_s.award_value_is_maximum, v_s.award_currency_code; end if;

  if exists (select 1 from scholarship.scholarships s join s1460_before b using (id)
              where s.lifecycle_status is distinct from b.lifecycle_status or s.publication_status is distinct from b.publication_status or s.audience is distinct from b.audience) then
    raise exception 's1460: a lifecycle, publication or audience status changed';
  end if;

  if v_state = 'corrected' then
    perform scholarship.refresh_course_financial_calculations(null, v_id);
    insert into pipeline.admin_control_events(area, action, target, detail, actor)
    values ('scholarship', 's1460_toronto_international_scholar_total_correction', 'scholarship.scholarships',
            jsonb_build_object('source', 'PC-20261130-1235-ALL-LANES; stored evidence dbd5a94e (candidate 50903, extraction 83346)', 'id', v_id,
                               'from', jsonb_build_object('award_amount', 12500, 'award_value_is_maximum', false, 'award_duration_basis', null),
                               'to', jsonb_build_object('award_amount', 225000, 'award_value_is_maximum', true, 'award_duration_basis', 'program_duration', 'tiers', 4),
                               'reading', 'CAD 12,500 is the per-term payment of the two lower tiers; stated totals CAD 100,000 to 225,000'),
            security.system_actor_id());
  end if;
  raise notice 's1460: %', v_state;
end $s1460$;

do $e$
declare v jsonb := security.consumer_api_check_v1(); g record;
begin
  select * into g from s1460_guard;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'post-check: consumer API baseline changed: %', v;
  end if;
  if (select count(*) from cron.job where active) <> g.cron_before then raise exception 'post-check: active cron jobs changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> g.locks_before then raise exception 'post-check: manual locks changed'; end if;
end $e$;
