-- CF-247 s2413 Probe-ExactTitle (approved by name by the Platform Admin, PA-2027-01-02-2216; DELIVERY-CONTRACT.md section 5, engine test 2; found by S2-FieldConfig, 2 January 2027 16:56; author lane S2-Build). Database only.
-- Generic engine: no university, country, title or address is written here.
--   UniScout's probe took a page as the course's own only when it prints a code of the course. GOLD2 goes on: the register's code, the university's own code, then the exact unique title. Most pages of Canada and New Zealand
--   print no code, so the probe failed there although every other part of the engine proves those pages.
--   (1) security.uniscout_probe_proof_v1: what proves a probe page to be the course's: its code as before; else what the engine's one identity question (security.course_identity_v2) answers for the stored copy, and only when
--       it names this very course. That question already refuses a page that prints another course's code, and a title two courses share.
--   (2) security.capture_vet_v2 is security.capture_vet_v1 with one question more, whether the page is proved otherwise; v1 stays as it is for every other caller (it asks v2 with "no").
--   (3) security.uniscout_stage_v1 asks (1) and (2) for its probe pages. The drafted identity rule still needs the register's code on every probe page.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job. No setting, profile or value changes. Nothing is admitted by this file. Spend: none.
-- Replaces: security.capture_vet_v1 (now a call of capture_vet_v2, same answers); security.uniscout_stage_v1, by exact replacements
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2413-probe-exact-title-contract.spec.mjs; rolled-back database test supabase/tests/s2413_probe_exact_title.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.capture_vet_v1(uuid,text,jsonb)'::regprocedure)) <> '0f783cae83ae376e01ea98034d0c4147' then raise exception 's2413 pre-flight: security.capture_vet_v1 is not the version this file stands on'; end if;
  perform set_config('s2413.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

create function security.uniscout_probe_proof_v1(p_course uuid, p_text text, p_evidence uuid)
returns text
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2413: what proves that a probe page is this course's: 'cricos' or 'course_code' printed on it, else the basis of the engine's identity question for the stored copy, when it names this course; null: nothing
  select coalesce(security.uniscout_own_code_kind_v1(p_course, p_text),
                  (select i.basis from catalogue.courses c cross join lateral security.course_identity_v2(c.provider_id, p_evidence) i where c.id = p_course and p_evidence is not null and i.course_id = p_course limit 1))
$function$;

do $edit$
declare d text; r record;
begin
  -- the vet, with one argument more; the old one asks it with "no"
  d := pg_get_functiondef('security.capture_vet_v1(uuid,text,jsonb)'::regprocedure);
  for r in select * from (values
    (1, $a$security.capture_vet_v1(p_course uuid, p_text text, p_mapping jsonb)$a$, $b$security.capture_vet_v2(p_course uuid, p_text text, p_mapping jsonb, p_proved boolean)$b$),
    (2, $a$if security.uniscout_own_code_kind_v1(p_course, p_text) is null then$a$, $b$if p_proved is not true and security.uniscout_own_code_kind_v1(p_course, p_text) is null then$b$)) v(n, a, b) order by n loop
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2413: place % of the vet is not found exactly once', r.n; end if;
    d := replace(d, r.a, r.b);
  end loop;
  execute d;
end $edit$;

create or replace function security.capture_vet_v1(p_course uuid, p_text text, p_mapping jsonb)
returns jsonb
language sql stable security definer set search_path to 'pg_catalog', 'public'
as $function$
  -- CF-247 s1929 (part H): the vet of a fresh capture's page text; the whole body stands in security.capture_vet_v2 since s2413
  select security.capture_vet_v2(p_course, p_text, p_mapping, false)
$function$;

create function security.uniscout_probe_vet_v2(p_course uuid, p_text text, p_mapping jsonb, p_candidate jsonb, p_evidence uuid)
returns text
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s1933 (part H step 2), s2413: a probe page judged by the at-scale vet; the whole-page reason or null
  select case when p_text is null then null
              else security.capture_vet_v2(p_course, p_text, case when p_candidate is not null then jsonb_build_object('page_view', p_candidate) else coalesce(p_mapping, '{}'::jsonb) end,
                                           security.uniscout_probe_proof_v1(p_course, p_text, p_evidence) is not null)->>'fail' end
$function$;

do $edit2$
declare d text := pg_get_functiondef('security.uniscout_stage_v1(uuid,text,jsonb)'::regprocedure); r record;
begin
  for r in select * from (values
    (1, 5, $a$security.uniscout_probe_vet_v1((s->>'course_id')::uuid, v_text, v_mapping, v_cand)$a$, $b$security.uniscout_probe_vet_v2((s->>'course_id')::uuid, v_text, v_mapping, v_cand, (s->>'evidence_id')::uuid)$b$),
    (2, 3, $a$security.uniscout_own_code_on_page_v1((s->>'course_id')::uuid, v_text)$a$, $b$(security.uniscout_probe_proof_v1((s->>'course_id')::uuid, v_text, (s->>'evidence_id')::uuid) is not null)$b$),
    (3, 1, $a$security.uniscout_own_code_kind_v1((s->>'course_id')::uuid, v_text)$a$, $b$security.uniscout_probe_proof_v1((s->>'course_id')::uuid, v_text, (s->>'evidence_id')::uuid)$b$)) v(n, want, a, b) order by n loop
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> r.want then raise exception 's2413: place % of the stage is found % times, not %', r.n, (length(d) - length(replace(d, r.a, ''))) / length(r.a), r.want; end if;
    d := replace(d, r.a, r.b);
  end loop;
  execute d;
end $edit2$;

comment on function security.uniscout_probe_proof_v1(uuid, text, uuid) is 'CF-247 s2413: what proves a UniScout probe page to be the course''s own, in GOLD2 order: its code on the page, else the engine''s identity question for the stored copy.';
comment on function security.capture_vet_v2(uuid, text, jsonb, boolean) is 'CF-247 s2413: the vet of a fresh capture''s page text; p_proved: the page is proved to be the course''s own by other means than a printed code.';
comment on function security.uniscout_probe_vet_v2(uuid, text, jsonb, jsonb, uuid) is 'CF-247 s2413: a UniScout probe page judged by the vet, with the proof of its stored copy.';
revoke all on function security.uniscout_probe_proof_v1(uuid, text, uuid), security.capture_vet_v1(uuid, text, jsonb), security.capture_vet_v2(uuid, text, jsonb, boolean), security.uniscout_probe_vet_v2(uuid, text, jsonb, jsonb, uuid) from public, anon, authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.uniscout_probe_proof_v1', 'L2 capture', 'UniScout', 'What proves a probe page to be the course''s own, in GOLD2 order', 'active', '{}'::text[], 's2413', 'DELIVERY-CONTRACT.md section 5, test 2'),
  ('function', 'security.capture_vet_v2', 'L2 capture', 'UniScout', 'The vet of a capture''s page text, also for a page proved without a printed code', 'active', '{}'::text[], 's2413', 'security.capture_vet_v1 asks it with "no"'),
  ('function', 'security.uniscout_probe_vet_v2', 'L2 capture', 'UniScout', 'The vet of a probe page with the proof of its stored copy', 'active', '{security.uniscout_probe_vet_v1}'::text[], 's2413', 'DELIVERY-CONTRACT.md section 5, test 2')
on conflict do nothing;

do $post$
declare f text;
begin
  foreach f in array string_to_array('security.uniscout_probe_proof_v1(uuid,text,uuid) security.capture_vet_v1(uuid,text,jsonb) security.capture_vet_v2(uuid,text,jsonb,boolean) security.uniscout_probe_vet_v2(uuid,text,jsonb,jsonb,uuid) security.uniscout_stage_v1(uuid,text,jsonb)', ' ') loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then raise exception 's2413 read-back: % is open to a signed-in caller', f; end if; end loop;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2413.cron') then raise exception 's2413 read-back: the active jobs changed'; end if;
end $post$;
