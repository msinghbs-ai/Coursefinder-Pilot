-- CF-247 s1393 (30 Nov 2026, S1-Build; PC-20261130-0804-S1-REVIEW "study level and field of study; campus and location"): the GDAM course_attribute
-- domain (s1391) also takes campus, study level and field of study, through the same existing Enrich fields writer (security.enrich_apply_v1):
--   campus          the named campus must be exactly one of the provider's own campuses (by name, or by city when only one campus is there), and
--                   the campus name or city printed in the quote; the writer adds the course's campus link if it is not there.
--   level           the level must be one of ref.study_levels (by code or name), its words printed in the quote; written only when empty.
--   field_of_study  the field must be one of ref.fields_of_study (by code or name), its name printed in the quote; written only when empty.
-- Manual locks are kept by the writer. No new writer, queue, table or domain (no schema step beyond PASTE-S1391).
-- Gaps now (active courses 36,060): campus link 5,374, study level 213, field of study 247.
-- Replaces: security.structured_intake_facts_check_v1, security.structured_intake_field_admit_v1 (the course_attribute branch)
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $g$ begin
  if md5(pg_get_functiondef('security.structured_intake_facts_check_v1(text,jsonb)'::regprocedure)) <> 'f2ea4897db24e3143fda7d77c44c90be'
     or md5(pg_get_functiondef('security.structured_intake_field_admit_v1(uuid,jsonb)'::regprocedure)) <> 'b132d6e009951cf5f868239a87e284a1'
     or md5(pg_get_functiondef('security.enrich_apply_v1(bigint)'::regprocedure)) <> 'd70e0f95888e88745f77aff6779cbdd0' then
    raise exception 'CF-247 s1393: a GDAM function is not the expected live definition';
  end if;
end $g$;

create function pg_temp.s1393_patch(p_fn text, p_old text, p_new text) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn::regprocedure);
begin
  if (length(d) - length(replace(d, p_old, ''))) / length(p_old) <> 1 then raise exception 's1393: the anchor in % does not occur exactly once', p_fn; end if;
  execute replace(d, p_old, p_new);
end $f$;

-- the facts for the three new fields
select pg_temp.s1393_patch('security.structured_intake_facts_check_v1(text,jsonb)',
  $o$    if coalesce(p_facts->>'field', '') not in ('duration', 'delivery', 'international') then return 'field is duration, delivery or international'; end if;$o$,
  $n$    if coalesce(p_facts->>'field', '') not in ('duration', 'delivery', 'international', 'campus', 'level', 'field_of_study') then
      return 'field is duration, delivery, international, campus, level or field_of_study';
    end if;
    -- s1393
    if p_facts->>'field' = 'campus' and length(btrim(coalesce(p_facts->>'campus', ''))) not between 2 and 120 then return 'a campus states its name or city (2 to 120 characters)'; end if;
    if p_facts->>'field' = 'level' and length(btrim(coalesce(p_facts->>'level', ''))) not between 2 and 80 then return 'a level states its code or name (for example BA or Bachelor)'; end if;
    if p_facts->>'field' = 'field_of_study' and length(btrim(coalesce(p_facts->>'field_of_study', ''))) not between 2 and 120 then return 'a field of study states its code or name'; end if;$n$);

-- the adapter: resolve to the reference row or campus, check the quote, hand the writer its value
select pg_temp.s1393_patch('security.structured_intake_field_admit_v1(uuid,jsonb)',
  $o$    declare v_fe bigint; v_res text; v_ok boolean; v_job uuid;
    begin
      v_ok := case v_f->>'field'$o$,
  $n$    declare v_fe bigint; v_res text; v_ok boolean; v_job uuid; v_ref uuid; v_name text; v_n int; v_val jsonb;
    begin
      -- s1393: campus, level and field of study resolve to one reference row (or one of the provider's campuses) before the quote is checked
      if v_f->>'field' = 'campus' then
        select count(*), min(cp.id::text)::uuid, min(cp.name) into v_n, v_ref, v_name from catalogue.campuses cp
         where cp.provider_id = i.provider_id and coalesce(cp.status, 'active') = 'active'
           and (lower(btrim(cp.name)) = lower(btrim(v_f->>'campus')) or lower(btrim(cp.city)) = lower(btrim(v_f->>'campus')));
        if v_n <> 1 then
          return jsonb_build_object('status', 'held', 'reason', 'HELD:NO_MATCH: ' || case when v_n = 0 then 'no campus of this provider is named or in ' else 'more than one campus of this provider matches ' end || (v_f->>'campus'));
        end if;
        if strpos(lower(v_q), lower(btrim(v_f->>'campus'))) = 0 then
          return jsonb_build_object('status', 'held', 'reason', 'HELD:VALUE_NOT_IN_QUOTE: the campus is not printed in its quote');
        end if;
        v_val := jsonb_build_object('campuses', jsonb_build_array(jsonb_build_object('campus_id', v_ref, 'name', v_name)));
      elsif v_f->>'field' = 'level' then
        select l.id, l.short_code into v_ref, v_name from ref.study_levels l
         where upper(l.short_code) = upper(btrim(v_f->>'level')) or lower(l.name) = lower(btrim(v_f->>'level')) limit 1;
        if v_ref is null then return jsonb_build_object('status', 'held', 'reason', 'HELD:NO_MATCH: ' || (v_f->>'level') || ' is not a study level in the reference list'); end if;
        if v_q !~* (case v_name when 'BA' then '\mbachelor' when 'BH' then '\mhonours\M' when 'MA' then '\mmaster' when 'MC' then '\mmaster' when 'MR' then '\mmaster'
                               when 'ME' then '\mmaster' when 'DR' then '\m(doctor|phd)' when 'GC' then '\mgraduate certificate\M' when 'GD' then '\mgraduate diploma\M'
                               when 'AD' then '\madvanced diploma\M' when 'DP' then '\mdiploma\M' when 'AS' then '\massociate degree\M' when 'C1' then '\mcertificate i\M'
                               when 'C2' then '\mcertificate ii\M' when 'C3' then '\mcertificate iii\M' when 'C4' then '\mcertificate iv\M' when 'CT' then '\mcertificate\M'
                               when 'FN' then '\mfoundation\M' when 'SC' then '\mshort course\M'
                               else '\m' || regexp_replace((select l.name from ref.study_levels l where l.id = v_ref), '[^A-Za-z ]', '', 'g') || '\M' end) then  -- the CASE is in brackets: an IF condition ends at its first THEN
          return jsonb_build_object('status', 'held', 'reason', 'HELD:VALUE_NOT_IN_QUOTE: the study level is not printed in its quote');
        end if;
        v_val := jsonb_build_object('level_id', v_ref, 'code', v_name);
      elsif v_f->>'field' = 'field_of_study' then
        select f.id, f.name into v_ref, v_name from ref.fields_of_study f
         where coalesce(f.status, 'active') = 'active' and (f.code = btrim(v_f->>'field_of_study') or lower(f.name) = lower(btrim(v_f->>'field_of_study'))) limit 1;
        if v_ref is null then return jsonb_build_object('status', 'held', 'reason', 'HELD:NO_MATCH: ' || (v_f->>'field_of_study') || ' is not a field of study in the reference list'); end if;
        if strpos(lower(v_q), lower(v_name)) = 0 then return jsonb_build_object('status', 'held', 'reason', 'HELD:VALUE_NOT_IN_QUOTE: the field of study is not printed in its quote'); end if;
        v_val := jsonb_build_object('field_id', v_ref, 'name', v_name);
      end if;
      v_ok := v_f->>'field' in ('campus', 'level', 'field_of_study') or case v_f->>'field'$n$);

select pg_temp.s1393_patch('security.structured_intake_field_admit_v1(uuid,jsonb)',
  $o$              case v_f->>'field' when 'duration' then jsonb_build_object('value', (v_f->>'value')::numeric, 'unit', v_f->>'unit')$o$,
  $n$              case when v_val is not null then v_val when v_f->>'field' = 'duration' then jsonb_build_object('value', (v_f->>'value')::numeric, 'unit', v_f->>'unit')$n$);
select pg_temp.s1393_patch('security.structured_intake_field_admit_v1(uuid,jsonb)',
  $o$                                 when 'delivery' then jsonb_build_object('mode', v_f->>'mode')
                                 else jsonb_build_object('open', (v_f->>'open')::boolean) end,$o$,
  $n$                                 when v_f->>'field' = 'delivery' then jsonb_build_object('mode', v_f->>'mode')
                                 else jsonb_build_object('open', (v_f->>'open')::boolean) end,$n$);

do $post$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if md5(pg_get_functiondef('security.enrich_apply_v1(bigint)'::regprocedure)) <> 'd70e0f95888e88745f77aff6779cbdd0' then raise exception 'post-check: the Enrich fields writer changed'; end if;
end $post$;
