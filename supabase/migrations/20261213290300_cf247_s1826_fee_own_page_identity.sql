-- CF-247 s1826 (S2-Dev-B, 8 Dec 2026; COORD-20261208-452 item 1, from SPRINT-C): four JCU D74 fee rows written on 7 Dec (081132F, 074894M,
--   076291M, 085458G :d74:2027) sit 'unverified', and the same amounts now collide (NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING).
--   Cause: the table identity gate (security.course_fee_identity_gate_tg) quarantines a fee when the course page was bound on an identity the
--   country's tuition policy does not accept (here exact_title) unless security.fee_source_identity_proof_v1 proves the row. That proof looks only
--   at an official list row, a cricos_code_on_page binding, or a page_identity_reads row for the bound page; it never looks at the row's OWN
--   evidence. Each of the four rows' evidence is the international view of the course's active official link, and fields_v1 read the course's
--   own CRICOS code on it.
--   1. security.fee_own_page_identity_v1(course, evidence): true when the evidence's address (without query, fragment or trailing slash) is the
--      course's active official link or its bound page, the course code is a CRICOS code (security.cricos_code_ok_v1), and a fields_v1 or
--      page_text_v1 reading of that evidence lists the code. The identity gate accepts such a row (guarded edit).
--   2. security.fee_identity_reverify_v1(fee_ids, reason): puts an unverified tuition row back to active through the gate (the gate decides; a row
--      it still refuses stays unverified), logged with its reverse; at most fees.identity_reverify_max rows a call (new setting). Nothing deleted.
-- Replaces: nothing.
-- Retires: nothing.
-- G1: no job. G2: one setting. G3: no consumer object. Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','fees.identity_reverify_max','Fee identity re-verify: rows a call',
  'The most unverified tuition rows one call may put back through the identity gate.',
  'number','100',1,500,'rows',3693,'Fees','security.fee_identity_reverify_v1','s1826 COORD-20261208-452')
on conflict do nothing;

create or replace function security.fee_own_page_identity_v1(p_course uuid, p_evidence uuid)
returns boolean
language sql
stable
security definer
set search_path to ''
as $function$
  with c as (select c.id, c.provider_id, upper(btrim(c.course_code)) code from catalogue.courses c where c.id = p_course),
       e as (select lower(regexp_replace(regexp_replace(regexp_replace(btrim(x.source_url), '^https?://(www\.)?', '', 'i'), '[?#].*$', ''), '/+$', '')) k
               from pipeline.evidence_artifacts x where x.id = p_evidence)
  select coalesce((
    select security.cricos_code_ok_v1(c.provider_id, c.code)
       and exists (select 1 from (select l.url from catalogue.course_links l where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active'
                                  union all
                                  select p.url from pipeline.coverage_course_pages p where p.course_id = c.id and p.status = 'bound') u
                    where lower(regexp_replace(regexp_replace(regexp_replace(btrim(u.url), '^https?://(www\.)?', '', 'i'), '[?#].*$', ''), '/+$', '')) = e.k)
       and exists (select 1 from pipeline.reader_job_results r
                    where r.evidence_id = p_evidence and r.status = 'ok'
                      and ((r.route = 'fields_v1' and jsonb_typeof(r.output->'cricos_codes') = 'array' and r.output->'cricos_codes' ? c.code)
                        or (r.route = 'page_text_v1' and jsonb_typeof(r.output->'codes') = 'array'
                            and exists (select 1 from jsonb_array_elements(r.output->'codes') x where upper(x->>'code') = c.code))))
      from c, e), false)
$function$;
comment on function security.fee_own_page_identity_v1(uuid, uuid) is
  'CF-247 s1826 (COORD-20261208-452): the fee row''s own evidence is the course''s official link or bound page and a reader read the course''s own CRICOS code on it.';
revoke all on function security.fee_own_page_identity_v1(uuid, uuid) from public, anon, authenticated;
grant execute on function security.fee_own_page_identity_v1(uuid, uuid) to service_role;

do $edit$
declare
  v_sig regprocedure := 'security.course_fee_identity_gate_tg()'::regprocedure;
  v_def text := pg_get_functiondef('security.course_fee_identity_gate_tg()'::regprocedure);
  v_anchor text := $a$  if coalesce((security.fee_source_identity_proof_v1(new.course_id, new.source_id, new.source_fee_key, new.fee_type)->>'proved')::boolean, false) then return new; end if;$a$;
  v_new text := $a$  if coalesce((security.fee_source_identity_proof_v1(new.course_id, new.source_id, new.source_fee_key, new.fee_type)->>'proved')::boolean, false) then return new; end if;
  -- s1826 (COORD-20261208-452): the row's own evidence page, the course's official link or bound page, prints the course's own CRICOS code
  if new.evidence_id is not null and security.fee_own_page_identity_v1(new.course_id, new.evidence_id) then return new; end if;$a$;
begin
  if md5((select prosrc from pg_proc where oid = v_sig)) <> '93a76ad536a8c4b755c6c83a18810c22' then
    raise exception 's1826: security.course_fee_identity_gate_tg is not the body this change was written for';
  end if;
  if (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor) <> 1 then raise exception 's1826: gate anchor not found exactly once'; end if;
  execute replace(v_def, v_anchor, v_new);
  if position('fee_own_page_identity_v1' in pg_get_functiondef(v_sig)) = 0 then raise exception 's1826: gate edit not applied'; end if;
end $edit$;

create or replace function security.fee_identity_reverify_v1(p_fee_ids uuid[], p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare f record; v_now text; v_out jsonb := '[]'::jsonb; v_active integer := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;
  if cardinality(coalesce(p_fee_ids, '{}')) > security.pipeline_num_v1('fees.identity_reverify_max', 100) then raise exception 'INVALID_INPUT: too many rows a call (fees.identity_reverify_max)' using errcode = '22023'; end if;
  for f in select x.* from catalogue.course_fees x where x.id = any (p_fee_ids) and x.status = 'unverified' and x.fee_type = 'provider_current_tuition' order by x.id for update loop
    update catalogue.course_fees set status = 'active', updated_at = now() where id = f.id;  -- the identity and year gates decide
    select x.status into v_now from catalogue.course_fees x where x.id = f.id;
    if v_now = 'active' then v_active := v_active + 1; end if;
    insert into pipeline.admin_control_events(area, action, target, detail, actor)
    values ('fees', 'fee_identity_reverify', f.id::text,
            jsonb_build_object('table', 'catalogue.course_fees', 'row_id', f.id, 'course_id', f.course_id, 'field', 'status',
                               'before', jsonb_build_object('status', f.status), 'after', jsonb_build_object('status', v_now),
                               'own_page_identity', security.fee_own_page_identity_v1(f.course_id, f.evidence_id), 'reason', p_reason,
                               'decision', 'COORD-20261208-452 item 1', 'reverse', jsonb_build_object('status', 'unverified'), 'by', 'S2-Dev-B s1826'), null);
    v_out := v_out || jsonb_build_array(jsonb_build_object('fee_id', f.id, 'key', f.source_fee_key, 'status', v_now));
  end loop;
  return jsonb_build_object('active', v_active, 'rows', v_out);
end $function$;
comment on function security.fee_identity_reverify_v1(uuid[], text) is
  'CF-247 s1826 (COORD-20261208-452): puts unverified tuition rows back to active through the identity and year gates, logged with the reverse.';
revoke all on function security.fee_identity_reverify_v1(uuid[], text) from public, anon, authenticated;
grant execute on function security.fee_identity_reverify_v1(uuid[], text) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.fee_own_page_identity_v1', 'L4 admit', 'Admission', 'A fee row''s own evidence page proves the course identity', 'active', '{}'::text[], 's1826', 'COORD-20261208-452'),
  ('function', 'security.fee_identity_reverify_v1', 'L4 admit', 'Admission', 'Re-verifies unverified tuition rows through the gates', 'active', '{}'::text[], 's1826', 'COORD-20261208-452'),
  ('setting', 'fees.identity_reverify_max', 'L4 admit', 'Admission', 'Rows a re-verify call', 'active', '{}'::text[], 's1826', 'COORD-20261208-452')
on conflict do nothing;
