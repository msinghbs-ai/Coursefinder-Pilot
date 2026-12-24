CREATE OR REPLACE FUNCTION security.mdg_write_fence_trg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1538: one owner writes a course's intakes or fees at a time (s1533 generation fence)
-- s1564: in a governed transaction every write presents its course's claim (UNFENCED_GOVERNED_WRITE otherwise); other writes as before
declare v_course uuid := coalesce(new.course_id, old.course_id);
        v_key text := security.mdg_fence_key_v1(v_course, case tg_table_name when 'course_intakes' then 'intakes' else 'fees' end);
        v_claims jsonb := nullif(current_setting('mdg.claims', true), '')::jsonb; v_mine jsonb; r pipeline.work_resource_claims%rowtype;
        v_governed boolean := coalesce(current_setting('mdg.governed', true), '') = 'on';
        g record;
begin
  -- Serialise an enrolled specimen's drift decision with in-flight canonical writes.
  for g in select p.held from pipeline.module_golden_pages p
    join catalogue.courses c on c.provider_id=p.provider_id
    where p.retired_at is null and c.id=any(array[old.course_id,new.course_id]) and p.module=(case tg_table_name when 'course_intakes' then 'intakes' else 'fees' end)
    order by p.id for share of p loop
    -- CF-247 s2129 (release 117 item 2(a)): while a specimen is held, a governed write (the D74 identity, audience, year, basis and quote fences
    -- already applied by the governed writer) may still fill a fee the course does not have for that year and audience, with the previous-year
    -- roll-over that insert causes; every replacement, other update, delete and ungoverned write stays refused
    -- CF-247 s2138 (QA HOLD #2473 01:24:33): the exemption must be explicitly true; any NULL inside it refuses
    if g.held and (v_governed and tg_table_name = 'course_fees' and (
         (tg_op = 'INSERT'
          and not exists (select 1 from catalogue.course_fees f where f.course_id = new.course_id and f.status = 'active' and f.id <> new.id
                            and f.fee_year is not distinct from new.fee_year and f.audience is not distinct from new.audience))
         or (tg_op = 'UPDATE' and old.status = 'active' and new.status = 'superseded'
             and (to_jsonb(new) - array['status', 'updated_at', 'notes']) = (to_jsonb(old) - array['status', 'updated_at', 'notes'])
             -- CF-247 s2136 (QA HOLD #2467 23:17): notes unchanged, or exactly the roll-over's own note (security.course_previous_year_supersede_v1)
             and (new.notes is not distinct from old.notes
                  or coalesce(new.notes = coalesce(old.notes || ' | ', '') || 'superseded by the ' || security.d74_reporting_year_v1()
                                 || ' fee of the same course, type and audience (s1764) ' || to_char(now() at time zone 'Australia/Melbourne', 'YYYY-MM-DD'), false))
             and exists (select 1 from catalogue.course_fees f where f.course_id = old.course_id and f.status = 'active' and f.id <> old.id
                           and f.fee_type = old.fee_type and f.audience is not distinct from old.audience and f.fee_year > old.fee_year)))) is not true then
      raise exception 'GOLDEN_PAGE_HOLD: % %',tg_table_name,v_course using errcode='P0001';
    end if;
  end loop;
  v_mine := v_claims -> v_key;
  select * into r from pipeline.work_resource_claims x where x.resource_key = v_key;
  if v_mine is not null then
    if r.resource_key is null or r.state <> 'active' or r.claim_id::text is distinct from v_mine->>'claim_id'
       or r.generation <> (v_mine->>'generation')::bigint or r.lease_until <= clock_timestamp() then
      insert into pipeline.mdg_fence_events (resource_key, event, holder_owner, holder_generation, presented, table_name, op)
      values (v_key, 'stale_claim', r.owner, r.generation, v_mine, tg_table_name, tg_op);
      raise exception 'STALE_CLAIM: % (generation %, held now at %)', v_key, v_mine->>'generation', r.generation using errcode = 'P0001';
    end if;
  elsif v_governed then
    raise exception 'UNFENCED_GOVERNED_WRITE: % (governed work writes only courses it claimed)', v_key using errcode = 'P0001';
  elsif r.resource_key is not null and r.state = 'active' and r.lease_until > clock_timestamp() then
    insert into pipeline.mdg_fence_events (resource_key, event, holder_owner, holder_generation, presented, table_name, op)
    values (v_key, 'fenced', r.owner, r.generation, null, tg_table_name, tg_op);
    return null;  -- not written while another owner holds it, as for a manual lock
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $function$
