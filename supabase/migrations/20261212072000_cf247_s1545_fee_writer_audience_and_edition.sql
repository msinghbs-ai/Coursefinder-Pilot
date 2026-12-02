-- CF-247 s1545 (S1-Build, 3 Dec 2026; overnight fees and intakes build, Track W, F2 and F3). The fee AI writer never assumes the audience and never
-- mixes editions. Worker v1.0.88 (same release): the fee page reader answers international or domestic only when the row's own section says so,
-- otherwise not_stated.
-- Replaces: public.svc_fee_ai_record (in-place edit, live md5 90a9bfb569e6a1ff97e08f01ff20c855).
-- Retires: nothing.
--
-- Found (live schema dump, 3 Dec 2026 01:45 AEDT):
--   F2  the writer stored coalesce(r->>'audience', 'international'): a row with no audience became international. Fixture: Swinburne pages carry an
--       unlabelled domestic CSP block.
--   F3  step 3 grouped the matched rows by course only and took min(yearly) with max(fee_year), so one edition's amount could carry another edition's
--       year (fixture: VU 103891C, 36,800 = 2 x 18,400; the page shows 2027 19,500 a semester).
-- Fix:
--   F2  the audience is stored as answered (null when missing); a row whose audience is missing or not_stated is outcome audience_unproven and is never
--       matched or admitted (step 2 runs before matching). The reader is told never to assume international (worker v1.0.88).
--   F3  the rows are grouped by course and fee year; one edition is taken per course (the next year first, then the current year, then older years,
--       then a row with no year), so amount, basis, quote, unit and year all come from one edition. The existing outer bound
--       (fee year >= current year - 1) still applies before admission.
-- Admission rules, holds (fees.respect_holds_on), the identity gate, the fee guard and Layer 4 routes are unchanged. No canonical row is changed here.
set local lock_timeout = '5s';  -- fixed: lock wait for the function edit

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then
    raise exception 's1545 pre-check: consumer API baseline is not 75/48 without drift: %', v;
  end if;
  if md5(pg_get_functiondef('public.svc_fee_ai_record(uuid,jsonb,numeric,text)'::regprocedure)) <> '90a9bfb569e6a1ff97e08f01ff20c855' then
    raise exception 's1545 pre-check: svc_fee_ai_record is not the expected live definition';
  end if;
  if security.pipeline_num_v1('fees.respect_holds_on', 1) <> 1 then raise exception 's1545 pre-check: fees.respect_holds_on is not 1'; end if;
end $pre$;

create function pg_temp.s1545_edit(p_def text, p_old text[], p_new text[]) returns text language plpgsql as $f$
declare i int; v text := p_def;
begin
  for i in 1 .. cardinality(p_old) loop
    if (length(v) - length(replace(v, p_old[i], ''))) / length(p_old[i]) <> 1 then
      raise exception 's1545: fragment % does not occur exactly once', i;
    end if;
    v := replace(v, p_old[i], p_new[i]);
  end loop;
  return v;
end $f$;

do $w$
declare d text := pg_get_functiondef('public.svc_fee_ai_record(uuid,jsonb,numeric,text)'::regprocedure);
begin
  execute pg_temp.s1545_edit(d, array[
$o1$coalesce(r->>'audience', 'international'), nullif(r->>'fee_year', '')::int, left(r->>'quote', 500),$o1$,
$o2$      when x.audience <> 'international' then 'domestic'$o2$,
$o3$    select x.course_id, min(x.yearly) yearly, max(x.yearly) high, max(x.fee_year) fee_year, min(x.match_confidence) conf, min(x.title_similarity) sim,
           (array_agg(x.yearly_basis order by x.yearly))[1] basis, (array_agg(x.quote order by x.yearly))[1] quote, count(*) n,
           (array_agg(x.unit order by x.yearly))[1] unit, (array_agg(x.amount_min order by x.yearly))[1] published, (array_agg(x.units_covered order by x.yearly))[1] units,
           string_agg(distinct x.yearly_hold, '; ') hold, (array_agg(x.yearly_how order by x.yearly))[1] how
      from pipeline.fee_reader_rows x where x.queue_id = q.id and x.outcome = 'matched' group by x.course_id
$o3$],
  array[
$n1$nullif(btrim(r->>'audience'), ''), nullif(r->>'fee_year', '')::int, left(r->>'quote', 500),  -- s1545 (F2): stored as answered, never assumed$n1$,
$n2$      when x.audience is null or x.audience not in ('international', 'domestic') then 'audience_unproven'  -- s1545 (F2): missing or not_stated is never matched
      when x.audience <> 'international' then 'domestic'$n2$,
$n3$    -- s1545 (F3): one edition per course: the next year first, then the current year, then older years, then a row with no year; amount, basis,
    -- quote, unit and year all come from that edition
    select distinct on (e.course_id) e.* from (
      select x.course_id, min(x.yearly) yearly, max(x.yearly) high, x.fee_year fee_year, min(x.match_confidence) conf, min(x.title_similarity) sim,
             (array_agg(x.yearly_basis order by x.yearly))[1] basis, (array_agg(x.quote order by x.yearly))[1] quote, count(*) n,
             (array_agg(x.unit order by x.yearly))[1] unit, (array_agg(x.amount_min order by x.yearly))[1] published, (array_agg(x.units_covered order by x.yearly))[1] units,
             string_agg(distinct x.yearly_hold, '; ') hold, (array_agg(x.yearly_how order by x.yearly))[1] how
        from pipeline.fee_reader_rows x where x.queue_id = q.id and x.outcome = 'matched' group by x.course_id, x.fee_year) e
     order by e.course_id, case when e.fee_year = v_year + 1 then 0 when e.fee_year = v_year then 1 when e.fee_year is null then 3 else 2 end, e.fee_year desc nulls last
$n3$]);
end $w$;

do $post$
declare v jsonb := security.consumer_api_check_v1(); d text := pg_get_functiondef('public.svc_fee_ai_record(uuid,jsonb,numeric,text)'::regprocedure);
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 's1545 post-check: consumer API changed'; end if;
  if position('coalesce(r->>''audience'', ''international'')' in d) > 0 then raise exception 's1545 post-check: the audience is still defaulted'; end if;
  if position('group by x.course_id, x.fee_year) e' in d) = 0 then raise exception 's1545 post-check: the edition grouping is missing'; end if;
end $post$;
