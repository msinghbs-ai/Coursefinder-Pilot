-- CF-247 s1843 (S1-Build, 8 Dec 2026; S1ENG-20261208-057 E1, approved under COORD-20261208-465): English minimums are kept per band, never
--   collapsed to the lowest band. security.ielts_named_block_v1 already reads each band from the words naming it (VU 080229E: overall 7.0,
--   reading, listening and speaking 7.0, writing 6.5). But security.d74_english_proofs_v1 answered only the overall and the lowest band, and
--   security.d74_english_batch_v1 wrote the lowest band into all four components (VU would be written as 7.0 with every band 6.5).
--   1. The reader rule english.band_detail accepts "per_band" beside "lowest_only".
--   2. security.d74_english_proofs_v2: security.d74_english_proofs_v1 as live (prosrc md5 273192a399cb93a7d7bfba0660ecac8f), built from its live
--      definition, with a components column: the four bands as the named block prints them, or, for a reading proved by an every-band rule
--      ("no band below 6.0", "6.0 in each"), that one value for all four, which is what the page says.
--      - "lowest_only" no longer collapses: a block whose bands differ is held IELTS_BANDS_DIFFER (nothing is written).
--      - "per_band" writes the bands as printed.
--      - the on_filled comparison uses the bands (security.d74_english_on_filled_v2), so a live row whose writing band differs is superseded
--        under supersede_if_differs, or held under hold.
--   3. security.d74_english_proofs_v1 answers from v2 (same columns), so every reader of it (D74 tick, census, build qualification) gets the
--      same reasons.
--   4. security.d74_english_batch_v1 (prosrc md5 80f5ba11dd5164e49f033ad6bb5de430) reads v2 and writes the components v2 proved, in the
--      insert, the in-place supersede and the disposition's proposed value.
--   Other tests (PTE, TOEFL, OET) per band are E1 part two, a separate change.
-- Replaces: security.d74_english_proofs_v1 as live on 8 Dec 2026 (now answered from v2); security.d74_english_on_filled_v1 (by v2);
--   security.d74_english_batch_v1 as live on 8 Dec 2026 (the components it writes).
-- Retires: security.d74_english_on_filled_v1 (component register: retiring, replaced_by security.d74_english_on_filled_v2; no caller left).
-- G1: no job. G2: no new value (the existing reader rule english.band_detail gains an allowed choice). G3: no consumer object (the consumer
--   reads catalogue.course_english_requirements, whose shape is unchanged). Nothing dropped or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $pre$ begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_english_proofs_v1(uuid,uuid,integer)'::regprocedure) <> '273192a399cb93a7d7bfba0660ecac8f' then
    raise exception 's1843 pre-check: security.d74_english_proofs_v1 is not the body this change was written for';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure) <> '80f5ba11dd5164e49f033ad6bb5de430' then
    raise exception 's1843 pre-check: security.d74_english_batch_v1 is not the body this change was written for';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_english_on_filled_v1(text,uuid,numeric,numeric)'::regprocedure) <> '382be41595ed353f0c33b3860c0b988a' then
    raise exception 's1843 pre-check: security.d74_english_on_filled_v1 is not the body this change was written for';
  end if;
end $pre$;

-- 1. the band detail choice
update pipeline.reader_rule_keys
   set allowed = '["lowest_only", "per_band"]'::jsonb,
       help = 'lowest_only: an IELTS requirement is admitted only when every band has the same minimum (a block whose bands differ is held IELTS_BANDS_DIFFER). per_band: each band is written as the page prints it (s1843).'
 where field = 'english' and rule_key = 'band_detail';
do $k$ begin
  if not exists (select from pipeline.reader_rule_keys where field = 'english' and rule_key = 'band_detail' and allowed ? 'per_band') then
    raise exception 's1843: english.band_detail does not accept per_band';
  end if;
end $k$;

-- 2a. on_filled compares the bands
create or replace function security.d74_english_on_filled_v2(p_mode text, p_course uuid, p_overall numeric, p_components jsonb)
 returns text
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- s1843: security.d74_english_on_filled_v1 comparing the live IELTS row's four bands with the proven bands, not with the lowest band
  select case
    when not exists (select from catalogue.course_english_requirements r where r.course_id = p_course and r.status = 'active') then null
    when coalesce(p_mode, 'hold') <> 'supersede_if_differs' then 'FIELD_ALREADY_FILLED'
    when exists (select from catalogue.course_english_requirements r join ref.english_tests t on t.id = r.english_test_id and t.code = 'IELTS'
                  where r.course_id = p_course and r.status = 'active' and r.overall_score = p_overall and r.component_scores = p_components) then 'FIELD_ALREADY_FILLED'
    when exists (select from catalogue.course_english_requirements r join ref.english_tests t on t.id = r.english_test_id and t.code = 'IELTS'
                  where r.course_id = p_course and r.status = 'active') then 'ROW_SUPERSEDES'
    else 'FIELD_ALREADY_FILLED'
  end
$function$;
comment on function security.d74_english_on_filled_v2(text, uuid, numeric, jsonb) is
  'CF-247 s1843: null when the course has no active English requirement; else FIELD_ALREADY_FILLED, or ROW_SUPERSEDES when on_filled is supersede_if_differs and the live IELTS row differs from the proven overall and four bands.';
revoke all on function security.d74_english_on_filled_v2(text, uuid, numeric, jsonb) from public, anon, authenticated, service_role;

-- 2b. the proofs with their bands, built from the live definition
do $v2$
declare
  v_def text := pg_get_functiondef('security.d74_english_proofs_v1(uuid,uuid,integer)'::regprocedure);
  e record;
begin
  for e in select * from (values
    (1, $a$FUNCTION security.d74_english_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, minimum_band numeric, quote text, sha256 text, reason text)$a$,
        $a$FUNCTION security.d74_english_proofs_v2(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, minimum_band numeric, quote text, sha256 text, reason text, components jsonb)$a$),
    (2, $a$        when 'reader' then (r.output#>>'{ielts,lowest_band}')::numeric end minimum_band
    from readings r where r.source is not null$a$,
        $a$        when 'reader' then (r.output#>>'{ielts,lowest_band}')::numeric end minimum_band,
      -- s1843 (S1ENG-057 E1): the bands as the named block prints them; a reading proved by an every-band rule has that one value for all four
      case r.source when 'block' then jsonb_build_object('listening',(r.block->>'listening')::numeric,'reading',(r.block->>'reading')::numeric,
          'writing',(r.block->>'writing')::numeric,'speaking',(r.block->>'speaking')::numeric)
        when 'reader' then jsonb_build_object('listening',(r.output#>>'{ielts,lowest_band}')::numeric,'reading',(r.output#>>'{ielts,lowest_band}')::numeric,
          'writing',(r.output#>>'{ielts,lowest_band}')::numeric,'speaking',(r.output#>>'{ielts,lowest_band}')::numeric) end components
    from readings r where r.source is not null$a$),
    (3, $a$cfg.band_detail is distinct from 'lowest_only' then 'ENGLISH_SOURCE_NOT_ALLOWED'$a$,
        $a$coalesce(cfg.band_detail,'') not in ('lowest_only','per_band') then 'ENGLISH_SOURCE_NOT_ALLOWED'$a$),
    (4, $a$      -- s1805 (COORD-20261208-426 item 6): supersede_if_differs supersedes a live IELTS row that differs
$a$,
        $a$      -- s1843: lowest_only never collapses bands that differ; per_band writes them as printed
      when cfg.band_detail='lowest_only' and (select count(distinct x.v::numeric) from jsonb_each_text(e.components) x(k,v))>1 then 'IELTS_BANDS_DIFFER'
      -- s1805 (COORD-20261208-426 item 6): supersede_if_differs supersedes a live IELTS row that differs
$a$),
    (5, $a$    end
  from patterns e cross join cfg order by e.evidence_id$a$,
        $a$    end,
    e.components
  from patterns e cross join cfg order by e.evidence_id$a$)
  ) x(n, a, b) order by n loop
    if (length(v_def) - length(replace(v_def, e.a, ''))) / length(e.a) <> 1 then raise exception 's1843: proofs anchor % not found exactly once', e.n; end if;
    v_def := replace(v_def, e.a, e.b);
  end loop;
  if (length(v_def) - length(replace(v_def, 'security.d74_english_on_filled_v1(cfg.on_filled,e.course_id,e.overall,e.minimum_band)', '')))
     / length('security.d74_english_on_filled_v1(cfg.on_filled,e.course_id,e.overall,e.minimum_band)') <> 2 then
    raise exception 's1843: expected the on_filled check twice';
  end if;
  v_def := replace(v_def, 'security.d74_english_on_filled_v1(cfg.on_filled,e.course_id,e.overall,e.minimum_band)',
                          'security.d74_english_on_filled_v2(cfg.on_filled,e.course_id,e.overall,e.components)');
  execute v_def;
end $v2$;
comment on function security.d74_english_proofs_v2(uuid, uuid, integer) is
  'CF-247 s1843 (S1ENG-057 E1): the D74 IELTS proofs of a provider''s fields job, with the four bands as printed (components). english.band_detail lowest_only holds bands that differ (IELTS_BANDS_DIFFER); per_band writes them.';
revoke all on function security.d74_english_proofs_v2(uuid, uuid, integer) from public, anon, authenticated, service_role;

-- 3. v1 answers from v2, same columns
create or replace function security.d74_english_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 returns table(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, minimum_band numeric, quote text, sha256 text, reason text)
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- s1843: the same proofs as security.d74_english_proofs_v2, without the bands column
  select p.evidence_id, p.row_number, p.course_id, p.overall, p.minimum_band, p.quote, p.sha256, p.reason
    from security.d74_english_proofs_v2(p_provider, p_job, p_year) p
$function$;

-- 4. the batch writes the bands the proof proved
do $b$
declare
  v_def text := pg_get_functiondef('security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure);
  e record;
begin
  for e in select * from (values
    (1, $a$    select p.* from security.d74_english_proofs_v1(p_provider,p_job,p_year) p$a$,
        $a$    select p.* from security.d74_english_proofs_v2(p_provider,p_job,p_year) p  -- s1843: with the bands$a$),
    (2, $a$      count(distinct (p.overall,p.minimum_band)) readings$a$,
        $a$      count(distinct (p.overall,p.components)) readings$a$),
    (3, $a$    select p.evidence_id,p.row_number,p.course_id,p.overall,p.minimum_band,p.quote,p.sha256,
$a$,
        $a$    select p.evidence_id,p.row_number,p.course_id,p.overall,p.minimum_band,p.quote,p.sha256,p.components,
$a$),
    (4, $a$    overall numeric,minimum_band numeric,quote text,sha256 text,reason text)$a$,
        $a$    overall numeric,minimum_band numeric,quote text,sha256 text,reason text,components jsonb)$a$),
    (5, $a$        components:=jsonb_build_object('listening',item.minimum_band,'reading',item.minimum_band,'writing',item.minimum_band,'speaking',item.minimum_band);$a$,
        $a$        components:=coalesce(item.components,jsonb_build_object('listening',item.minimum_band,'reading',item.minimum_band,'writing',item.minimum_band,'speaking',item.minimum_band));  -- s1843$a$),
    (6, $a$          components:=jsonb_build_object('listening',item.minimum_band,'reading',item.minimum_band,
            'writing',item.minimum_band,'speaking',item.minimum_band);$a$,
        $a$          components:=coalesce(item.components,jsonb_build_object('listening',item.minimum_band,'reading',item.minimum_band,
            'writing',item.minimum_band,'speaking',item.minimum_band));  -- s1843: the bands as proved$a$),
    (7, $a$'component_scores',jsonb_build_object('listening',item.minimum_band,'reading',item.minimum_band,'writing',item.minimum_band,'speaking',item.minimum_band))$a$,
        $a$'component_scores',coalesce(item.components,jsonb_build_object('listening',item.minimum_band,'reading',item.minimum_band,'writing',item.minimum_band,'speaking',item.minimum_band)))$a$)
  ) x(n, a, b) order by n loop
    if (length(v_def) - length(replace(v_def, e.a, ''))) / length(e.a) <> 1 then raise exception 's1843: batch anchor % not found exactly once', e.n; end if;
    v_def := replace(v_def, e.a, e.b);
  end loop;
  execute v_def;
end $b$;

-- read back
do $rb$
declare v jsonb;
begin
  if exists (select from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname <> 'pg_catalog' and p.prosrc like '%d74_english_on_filled_v1(%' and p.proname <> 'd74_english_on_filled_v1') then
    raise exception 's1843 read-back: a caller of d74_english_on_filled_v1 is left';
  end if;
  if position('d74_english_proofs_v2' in pg_get_functiondef('security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) = 0
     or position('d74_english_proofs_v2' in pg_get_functiondef('security.d74_english_proofs_v1(uuid,uuid,integer)'::regprocedure)) = 0 then
    raise exception 's1843 read-back: the batch or v1 does not read v2';
  end if;
  -- the named block keeps each band (VU 080229E wording)
  v := security.ielts_named_block_v1('IELTS (Academic): minimum overall band of 7.0 (with no individual band less than 7.0 in reading, listening and speaking and no less than 6.5 in the writing band) or equivalent.');
  if (v->>'writing')::numeric <> 6.5 or (v->>'reading')::numeric <> 7 or (v->>'overall')::numeric <> 7 then
    raise exception 's1843 read-back: the named block did not keep the writing band';
  end if;
end $rb$;

-- component register
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.d74_english_proofs_v2', 'Layer 2', 'English', 'D74 IELTS proofs with the four bands as printed; lowest_only holds bands that differ, per_band writes them', 'active', array['security.d74_english_proofs_v1'], 's1843', 'S1ENG-20261208-057 E1'),
  ('function', 'security.d74_english_on_filled_v2', 'Layer 2', 'English', 'English on_filled decision comparing the four bands', 'active', array['security.d74_english_on_filled_v1'], 's1843', 'S1ENG-20261208-057 E1')
on conflict do nothing;
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaced_by, retire_after, introduced_in, note) values
  ('function', 'security.d74_english_on_filled_v1', 'Layer 2', 'English', 'English on_filled decision (lowest band)', 'retiring', 'security.d74_english_on_filled_v2',
   current_date + 14,  -- fixed: hygiene.retire_after_days default
   's1805', 's1843: replaced by security.d74_english_on_filled_v2; no caller left')
on conflict do nothing;
