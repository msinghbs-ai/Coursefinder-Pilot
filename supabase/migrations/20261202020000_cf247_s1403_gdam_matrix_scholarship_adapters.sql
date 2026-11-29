-- CF-247 s1403 (30 Nov 2026, S2-Build, PC-20261130-0858-GDAM-PARALLEL items 1 and 2; integration S1-Build): two isolated GDAM adapters, new functions only.
-- No shared function, domain list, constraint, queue, job or table changes: S1-Build wires them into security.structured_intake_record_v1 when it releases
-- its current slice (one line each, listed at the end).
--
-- 1. security.gdam_entry_matrix_admit_v1(item, proofs): a provider academic entry matrix (field p_entry_matrix) submitted as domain aer, scope
--    provider_minimum, goes to the existing entry matrix writer public.svc_entry_matrix_record on a run of the provider's own registered source, proved on
--    the platform's stored copy of that source. Every row must print, in its own proved quote, its country, its qualification and its minimum (and the
--    number and scale when a minimum value is given); its study level is printed in its quote or in a proved heading quote. A failing row holds the whole
--    candidate (nothing is half-written). The writer then applies its own rules (known country, confidence, quote, scale, completeness, first-run and change
--    review in Layer 4) and the existing machine and partial admission rules decide; a person decides anything else. An unchanged stored copy already read
--    is not read again; a pending matrix review holds the candidate.
-- 2. security.gdam_scholarship_gate_v1(item, proofs): write-free. Decides whether a proved scholarship candidate meets the rules the existing writer
--    security.scholarship_admit_from_provider_page_v1 checks (named award, single award page on the provider's site, explicitly open to international
--    students and not negated, a current round, value printed in its quote), keeps edition, nationality and course mapping exactly as printed, and returns
--    the page facts that writer reads. Writing needs a 'gdam' candidate source (pipeline.scholarship_page_candidates_source_check), a schema step for
--    S1-Build and S1-Scholarship-Claude; publication stays with the Platform Admin.
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $g$ begin
  if md5(pg_get_functiondef('public.svc_entry_matrix_record(uuid,jsonb,numeric,text)'::regprocedure)) <> '0d8968e7c9efb2623333a2ec51abc790'
     or md5(pg_get_functiondef('security.scholarship_admit_from_provider_page_v1(bigint)'::regprocedure)) <> '4084041279e0eba76c5f3cbd985e7fbe' then
    raise exception 'CF-247 s1403: a domain writer is not the definition these adapters were written against';
  end if;
end $g$;

-- the text of proof n (0-based) when the verifier found it on a stored copy, with that copy's evidence id
create or replace function security.gdam_proof_v1(p_candidate jsonb, p_proofs jsonb, p_n int)
returns table (quote text, final_url text, evidence_id uuid) language sql stable set search_path to '' as $f$
  select p_candidate->'proof'->p_n->>'quote', p_candidate->'proof'->p_n->>'final_url', (x.value->>'evidence_id')::uuid
    from jsonb_array_elements(coalesce(p_proofs, '[]'::jsonb)) x
   where (x.value->>'i')::int = p_n and coalesce((x.value->>'found')::boolean, false) and x.value->>'evidence_id' is not null
   limit 1
$f$;
revoke all on function security.gdam_proof_v1(jsonb, jsonb, int) from public, anon, authenticated;
comment on function security.gdam_proof_v1(jsonb, jsonb, int) is 'CF-247 s1403: one GDAM proof (quote, page, evidence) when the verifier found it on the platform''s stored copy; nothing when it did not.';

-- words of a value are printed in a quote: case, spacing and thousands separators are ignored
create or replace function security.gdam_printed_v1(p_quote text, p_words text)
returns boolean language sql immutable set search_path to '' as $f$
  select coalesce(btrim(p_words), '') <> '' and strpos(lower(regexp_replace(replace(coalesce(p_quote, ''), ',', ''), '\s+', ' ', 'g')),
                                                       lower(regexp_replace(replace(btrim(p_words), ',', ''), '\s+', ' ', 'g'))) > 0
$f$;
comment on function security.gdam_printed_v1(text, text) is 'CF-247 s1403: true when the words are printed in the quote (case, spacing and thousands separators ignored).';

create or replace function security.gdam_entry_matrix_admit_v1(p_item uuid, p_proofs jsonb)
returns jsonb language plpgsql volatile security definer set search_path to '' as $f$
declare
  i pipeline.structured_intake_items%rowtype; f jsonb; x jsonb; src pipeline.entry_matrix_sources%rowtype; v_ev uuid; v_hash text; v_url text;
  q record; h record; n int := 0; v_rows jsonb := '[]'::jsonb; v_cc text; v_cname text; v_run uuid; v_res jsonb;
  v_conf numeric := security.pipeline_num_v1('structured_intake.confidence_verified', 0.9);
  v_x text;
  held text;
begin
  select * into i from pipeline.structured_intake_items where id = p_item;
  if i.id is null then raise exception 'INVALID_INPUT: unknown intake item'; end if;
  if i.domain <> 'aer' or i.scope <> 'provider_minimum' then return jsonb_build_object('status', 'held', 'reason', 'HELD:SCOPE: a provider entry matrix is domain aer, scope provider_minimum'); end if;
  f := i.candidate->'facts';
  v_x := 'gdam-' || i.submitter || '-' || i.id;
  if jsonb_typeof(f->'rows') <> 'array' or jsonb_array_length(f->'rows') = 0 then return jsonb_build_object('status', 'held', 'reason', 'HELD:FACTS: rows is a list of matrix rows'); end if;
  -- the provider's own registered source, and the platform's stored copy every row quote is proved on
  v_url := security.structured_intake_url_v1(f->>'source_url');
  select s.* into src from pipeline.entry_matrix_sources s
   where s.provider_id = i.provider_id and security.structured_intake_url_v1(s.url) = v_url and s.status <> 'inactive' order by s.read_at desc nulls last limit 1;
  if src.id is null then return jsonb_build_object('status', 'held', 'reason', 'HELD:SOURCE_NOT_REGISTERED: ' || coalesce(f->>'source_url', 'no source_url') || ' is not a registered entry source of the provider'); end if;
  if exists (select 1 from pipeline.manual_locks l where l.entity = 'provider' and l.entity_id = i.provider_id and l.field in ('entry_matrix', 'entry_requirements', 'all')) then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:MANUAL_LOCK');
  end if;
  for x in select value from jsonb_array_elements(f->'rows') loop
    n := n + 1;
    select * into q from security.gdam_proof_v1(i.candidate, p_proofs, coalesce((x->>'quote_index')::int, -1));
    if q.quote is null then held := format('row %s: its quote is not proved on a stored copy', n); exit; end if;
    if security.structured_intake_url_v1(q.final_url) <> v_url then held := format('row %s: its quote is on another page than the source', n); exit; end if;
    if v_ev is null then v_ev := q.evidence_id; elsif q.evidence_id <> v_ev then held := format('row %s: its quote is on another stored copy than row 1', n); exit; end if;
    v_cc := upper(coalesce(x->>'country_code', ''));
    select k.name into v_cname from ref.countries k where k.iso_alpha2 = v_cc;
    if v_cname is null then held := format('row %s: %s is not an ISO 3166 alpha-2 country', n, coalesce(x->>'country_code', 'no country_code')); exit; end if;
    if not (security.gdam_printed_v1(q.quote, v_cname) or security.gdam_printed_v1(q.quote, x->>'country_name')
            and exists (select 1 from ref.countries k where k.iso_alpha2 = v_cc and (lower(k.official_name) = lower(x->>'country_name') or lower(k.name) = lower(x->>'country_name')))) then
      held := format('row %s: the country %s is not printed in its quote', n, v_cname); exit;
    end if;
    if not security.gdam_printed_v1(q.quote, x->>'qualification_name') then held := format('row %s: the qualification is not printed in its quote', n); exit; end if;
    if not security.gdam_printed_v1(q.quote, x->>'min_grade') then held := format('row %s: the minimum is not printed in its quote', n); exit; end if;
    if (x->>'min_value') is not null and (coalesce(x->>'grade_scale', 'none') = 'none'
        or not exists (select 1 from regexp_matches(replace(q.quote, ',', ''), '([0-9]+(\.[0-9]+)?)', 'g') m where m[1]::numeric = (x->>'min_value')::numeric)) then
      held := format('row %s: the minimum value and its scale are not both stated and printed', n); exit;
    end if;
    if not security.gdam_printed_v1(q.quote, x->>'study_level') then
      select * into h from security.gdam_proof_v1(i.candidate, p_proofs, coalesce((x->>'level_quote_index')::int, -1));
      if h.quote is null or h.evidence_id <> v_ev or not security.gdam_printed_v1(h.quote, x->>'study_level') then
        held := format('row %s: the study level is not printed in its quote or a proved heading quote', n); exit;
      end if;
    end if;
    v_rows := v_rows || jsonb_build_array(jsonb_build_object('country_code', v_cc, 'country_name', v_cname, 'qualification_name', x->>'qualification_name',
      'study_level', x->>'study_level', 'min_grade', x->>'min_grade', 'min_value', x->'min_value', 'grade_scale', coalesce(x->>'grade_scale', 'none'),
      'benchmark_band', x->>'benchmark_band', 'conditions', coalesce(x->'conditions', '{}'::jsonb), 'quote', q.quote, 'confidence', v_conf));
  end loop;
  if held is not null then return jsonb_build_object('status', 'held', 'reason', 'HELD:ROW_NOT_PROVED: ' || held, 'extractor', v_x); end if;
  select e.content_hash into v_hash from pipeline.evidence_artifacts e where e.id = v_ev;
  if v_hash is null then return jsonb_build_object('status', 'held', 'reason', 'HELD:NO_STORED_COPY: the proved copy has no content hash'); end if;
  if exists (select 1 from pipeline.layer4_review_items o where o.entity_type = 'provider' and o.entity_id = i.provider_id
               and o.field_code in ('entry_matrix_first_run', 'entry_matrix_change') and o.status = 'pending') then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:READ_WAITING: a matrix reading of this provider is waiting in Layer 4');
  end if;
  -- one run per stored copy (unique source and content hash): a copy already read into the matrix is not read again; a copy being read waits;
  -- a copy whose reading failed or kept no row takes the producer's rows on its own run, with the earlier result kept in its history
  select r.id, r.state, coalesce(r.rows_admitted, 0) rows_in into h from pipeline.entry_matrix_runs r where r.source_id = src.id and r.content_hash = v_hash for update;
  if h.id is not null and h.state = 'done' and h.rows_in > 0 then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:UNCHANGED: this stored copy of the source was already read into the matrix');
  elsif h.id is not null and h.state in ('queued', 'leased') then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:READ_RUNNING: this stored copy of the source is being read');
  elsif h.id is not null then
    update pipeline.entry_matrix_runs
       set previous_results = previous_results || jsonb_build_array(jsonb_build_object('state', state, 'error', error, 'result', result, 'rows_admitted', rows_admitted,
             'at', now(), 'reason', 'CF-247 s1403: rows submitted by ' || i.submitter || ' (GDAM item ' || i.id || ') recorded on this stored copy')),
           state = 'leased', attempts = attempts + 1, error = null, updated_at = now()
     where id = h.id returning id into v_run;
  else
    insert into pipeline.entry_matrix_runs (provider_id, source_id, content_hash, state, attempts, cost_usd, previous_results)
    values (i.provider_id, src.id, v_hash, 'leased', 1, 0, '[]'::jsonb) returning id into v_run;
  end if;
  v_res := public.svc_entry_matrix_record(v_run, jsonb_build_object('reader', v_x, 'worker', 'gdam', 'rows', v_rows, 'edition', f->>'edition', 'intake_year', f->'intake_year',
             'completeness', jsonb_build_object('status', case when coalesce((f->>'complete')::boolean, false) then 'complete' else 'partial' end, 'basis', 'producer ' || i.submitter)),
             0, null);
  return jsonb_build_object('writer', 'public.svc_entry_matrix_record', 'extractor', v_x, 'evidence_id', v_ev, 'run_id', v_run, 'writer_result', v_res,
    'status', case when v_res->>'status' in ('layer4', 'admitted') then 'proposed' else 'held' end,
    'reason', case v_res->>'status' when 'layer4' then 'PROPOSED: ' || (v_res->>'rows') || ' matrix row(s) proposed; the matrix machine rules decide, otherwise a person'
                                   when 'admitted' then 'PROPOSED: ' || (v_res->>'rows') || ' matrix row(s) recorded by the writer'
                                   when 'error' then 'HELD:WRITER: ' || coalesce((select r.error from pipeline.entry_matrix_runs r where r.id = v_run), 'writer refused')
                                   else 'HELD:WRITER: no row kept by the writer (' || coalesce(v_res->>'dropped', '0') || ' dropped)' end);
end $f$;
revoke all on function security.gdam_entry_matrix_admit_v1(uuid, jsonb) from public, anon, authenticated;
comment on function security.gdam_entry_matrix_admit_v1(uuid, jsonb) is 'CF-247 s1403: GDAM adapter for a provider academic entry matrix (domain aer, scope provider_minimum) to the existing writer public.svc_entry_matrix_record; every row''s country, qualification, minimum, value and scale, and study level printed in proved quotes of the provider''s registered source.';

create or replace function security.gdam_scholarship_gate_v1(p_item uuid, p_proofs jsonb)
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
declare
  i pipeline.structured_intake_items%rowtype; f jsonb; v_name text; v_award text; p record; v_ev uuid; v_q text := ''; v_all text := ''; n int;
  v_close date; v_today date := (now() at time zone 'Australia/Melbourne')::date; v_value jsonb; v_amount numeric;
begin
  select * into i from pipeline.structured_intake_items where id = p_item;
  if i.id is null then raise exception 'INVALID_INPUT: unknown intake item'; end if;
  if i.domain <> 'scholarship' then return jsonb_build_object('status', 'held', 'reason', 'HELD:SCOPE: not a scholarship candidate'); end if;
  f := i.candidate->'facts';
  v_name := btrim(coalesce(f->>'name', ''));
  v_award := security.structured_intake_url_v1(f->>'award_url');
  if length(v_name) < 8 or v_name !~* '(scholarship|bursary|award|grant|fee (remission|reduction|waiver|discount)|tuition (discount|reduction|waiver))' then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:FACTS: name is the award''s printed title');
  end if;
  if v_award is null or not security.url_on_provider_sites(f->>'award_url', i.provider_id) then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:NOT_PROVIDER_SITE: award_url is the award''s own page on the provider''s site');
  end if;
  -- the quotes proved on the award page's stored copy (one copy)
  for n in 0 .. coalesce(jsonb_array_length(i.candidate->'proof'), 0) - 1 loop
    select * into p from security.gdam_proof_v1(i.candidate, p_proofs, n);
    continue when p.quote is null or security.structured_intake_url_v1(p.final_url) <> v_award;
    if v_ev is null then v_ev := p.evidence_id; end if;
    continue when p.evidence_id <> v_ev;
    v_q := v_q || ' ' || p.quote;
  end loop;
  if v_ev is null then return jsonb_build_object('status', 'held', 'reason', 'HELD:NO_AWARD_PAGE_PROOF: no quote is proved on the award page''s stored copy'); end if;
  if not security.gdam_printed_v1(v_q, v_name) then return jsonb_build_object('status', 'held', 'reason', 'HELD:NAME_NOT_IN_QUOTE: the award title is not printed on its page'); end if;
  -- explicitly open to international students, and not negated (as sch-audience.ts scholarshipIntlNegated)
  if v_q !~* '\m(international|overseas)\M' then return jsonb_build_object('status', 'held', 'reason', 'HELD:AUDIENCE: no proved quote says the award is open to international students'); end if;
  if v_q ~* '(not|n''t)\s+(valid|available|eligible|open|applicable|offered)\s+(to|for)\s+(international|overseas)|international students are (not eligible|ineligible)|excludes? international|domestic (students )?only|only open to domestic' then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:AUDIENCE: a proved quote excludes international students');
  end if;
  -- a current round: a stated close date not past (Melbourne), printed in a proved quote; or ongoing words printed
  if (f->>'application_close') ~ '^\d{4}-\d{2}-\d{2}$' then
    v_close := (f->>'application_close')::date;
    if v_close < v_today then return jsonb_build_object('status', 'held', 'reason', 'HELD:EDITION: the application round closed ' || v_close); end if;
    if not (security.gdam_printed_v1(v_q, to_char(v_close, 'FMDD FMMonth YYYY')) or security.gdam_printed_v1(v_q, to_char(v_close, 'FMMonth FMDD, YYYY'))
            or security.gdam_printed_v1(v_q, to_char(v_close, 'FMDD/MM/YYYY')) or security.gdam_printed_v1(v_q, to_char(v_close, 'YYYY-MM-DD'))) then
      return jsonb_build_object('status', 'held', 'reason', 'HELD:EDITION: the close date is not printed in a proved quote');
    end if;
  elsif v_q !~* '\m(ongoing|open all year|rolling|automatically (considered|assessed|awarded)|no application (is )?required)\M' then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:EDITION: no current close date or ongoing round is printed');
  end if;
  -- value: an amount with its currency mark, or a percentage, printed in a proved quote; otherwise the award is kept as text only (never invented)
  if jsonb_typeof(f->'amount') = 'number' then
    v_amount := (f->>'amount')::numeric;
    if not exists (select 1 from regexp_matches(replace(v_q, ',', ''), '(?:A\$|AU\$|AUD\s?|NZ\$|NZD\s?|CA\$|C\$|CAD\s?|US\$|USD\s?|\$|£|€)\s?([0-9]+(\.[0-9]+)?)', 'g') m where m[1]::numeric = v_amount) then
      return jsonb_build_object('status', 'held', 'reason', 'HELD:VALUE_NOT_IN_QUOTE: the amount and its currency are not printed in a proved quote');
    end if;
    v_value := jsonb_build_object('kind', 'fixed_amount', 'amount', v_amount, 'currency', f->>'currency',
                 'maximum', v_q ~* ('(up to|a maximum of|maximum (of )?|not exceeding|no more than|capped at)\s*(the value of\s*|a total of\s*)?(A\$|AU\$|AUD\s?|\$)?\s?' || replace(to_char(v_amount, 'FM999,999,990'), ',', ',?')));
  elsif jsonb_typeof(f->'percentage') = 'number' then
    if not exists (select 1 from regexp_matches(v_q, '([0-9]+(\.[0-9]+)?)\s?(%|per cent|percent)', 'g') m where m[1]::numeric = (f->>'percentage')::numeric) then
      return jsonb_build_object('status', 'held', 'reason', 'HELD:VALUE_NOT_IN_QUOTE: the percentage is not printed in a proved quote');
    end if;
    v_value := jsonb_build_object('kind', 'percentage', 'percentage', (f->>'percentage')::numeric, 'basis', f->>'percentage_basis');
  else
    v_value := jsonb_build_object('kind', 'text_only');
  end if;
  return jsonb_build_object('status', 'ready', 'reason', 'READY: meets the provider-page admission rules; the writer re-checks them',
    'writer', 'security.scholarship_admit_from_provider_page_v1', 'evidence_id', v_ev, 'award_url', f->>'award_url',
    'facts', jsonb_build_object('extractor', 'gdam-' || i.submitter || '-' || i.id, 'international', true,
      'admission', jsonb_build_object('name', v_name, 'detail_page', true, 'international_explicit', true, 'offered', true, 'admit', true),
      'value', v_value, 'application_close', f->>'application_close', 'edition', i.candidate->>'edition',
      -- printed as given, never widened: nationality or domicile lists and the exact course are kept for the mapping writer
      'eligible_countries', coalesce(f->'eligible_countries', f->'eligible_domicile_and_parent_heritage'), 'course_id', case when i.scope = 'exact_course' then i.course_id end,
      'conditions', coalesce(f->'eligibility', f->'source_conditions')));
end $f$;
revoke all on function security.gdam_scholarship_gate_v1(uuid, jsonb) from public, anon, authenticated;
comment on function security.gdam_scholarship_gate_v1(uuid, jsonb) is 'CF-247 s1403: write-free GDAM gate for a scholarship candidate: the provider-page admission rules on proved quotes of the award page, a current round, the value printed; returns the page facts for security.scholarship_admit_from_provider_page_v1. Publication stays with the Platform Admin.';

-- Wiring for S1-Build (not done here: security.structured_intake_record_v1 is S1-Build's shared function):
--   aer branch, before HELD:SCOPE:  if i.scope = 'provider_minimum' then v_fa := security.gdam_entry_matrix_admit_v1(i.id, v_proofs); v_status := v_fa->>'status'; v_reason := v_fa->>'reason'; ...
--   scholarship branch:              v_fa := security.gdam_scholarship_gate_v1(i.id, v_proofs); held unless ready; writing waits for the 'gdam' candidate source schema step.
