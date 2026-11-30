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
-- 2. security.gdam_scholarship_admit_v1(item, proofs): a scholarship candidate becomes one extraction of the award page (cost 0) whose checks are computed
--    from quotes proved on the award page's stored copy, and the existing lifecycle writer security.scholarship_ai_apply_v1 decides: a new award through its
--    discovered page candidate (security.scholarship_admit_from_provider_page_v1), an admitted award re-applied (security.scholarship_sweep_apply_v1: value,
--    dates, levels, named courses) or withdrawn (security.scholarship_admission_withdraw_v1, never a published award). Title, international audience (not
--    negated), value, close date (a current round), levels and named courses are each proved on their own quote; anything unproved holds the package, so an
--    incomplete package never rejects a candidate or withdraws an award. No new candidate source: an award page not yet discovered is held. Publication,
--    nationality and course-mapping decisions stay with their owners.
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $g$ begin
  if md5(pg_get_functiondef('public.svc_entry_matrix_record(uuid,jsonb,numeric,text)'::regprocedure)) <> '0d8968e7c9efb2623333a2ec51abc790'
     or md5(pg_get_functiondef('security.scholarship_admit_from_provider_page_v1(bigint)'::regprocedure)) <> '4084041279e0eba76c5f3cbd985e7fbe'
     or md5(pg_get_functiondef('security.scholarship_ai_apply_v1(bigint)'::regprocedure)) <> 'e7d06196079482462df8128241b526be' then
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

create or replace function security.gdam_scholarship_admit_v1(p_item uuid, p_proofs jsonb)
returns jsonb language plpgsql volatile security definer set search_path to '' as $f$
-- A scholarship candidate becomes one extraction of the award page (extractor gdam-<producer>-<item>, cost 0) whose answer is the producer's facts and
-- whose checks are computed here from quotes proved on the award page's stored copy; the existing lifecycle writer security.scholarship_ai_apply_v1 then
-- admits a new award through its page candidate, re-applies an admitted award (value, dates, levels, named courses through security.scholarship_sweep_apply_v1)
-- or withdraws it (security.scholarship_admission_withdraw_v1, never a published award). Every fact the writer would act on must be proved, so an incomplete
-- package is held and never rejects a candidate or withdraws an award. Publication, nationality decisions and course mapping decisions stay with their owners.
declare
  i pipeline.structured_intake_items%rowtype; f jsonb; v_x text; v_name text; v_url text; v_norm text; p record; v_ev uuid; v_all text := '';
  q_name text; q_aud text; q_off text; q_val text; q_dates text; q_lvl text; v_today date := (now() at time zone 'Australia/Melbourne')::date;
  v_close date; v_open date; v_val jsonb; v_amount numeric; v_max boolean := false; v_found text[] := '{}'; v_missing text[] := '{}'; t text;
  v_sid uuid; v_cid bigint; v_store text; v_hash text; v_e bigint; v_res jsonb; v_withdraw boolean := false;
  v_old jsonb := '{}'::jsonb; v_carry text[] := '{}'; a_value jsonb; a_levels jsonb; a_lq text; a_close text; a_open text; a_dq text; v_courses jsonb;
  k_name boolean; k_aud boolean; k_off boolean; k_val boolean; k_dates boolean; k_lvl boolean;
begin
  select * into i from pipeline.structured_intake_items where id = p_item;
  if i.id is null then raise exception 'INVALID_INPUT: unknown intake item'; end if;
  if i.domain <> 'scholarship' then return jsonb_build_object('status', 'held', 'reason', 'HELD:SCOPE: not a scholarship candidate'); end if;
  f := i.candidate->'facts'; v_x := 'gdam-' || i.submitter || '-' || i.id;
  v_name := btrim(coalesce(f->>'name', '')); v_url := f->>'award_url';
  if length(v_name) < 8 or v_name !~* '(scholarship|bursary|award|grant|fee (remission|reduction|waiver|discount)|tuition (discount|reduction|waiver))' then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:FACTS: name is the award''s printed title');
  end if;
  if v_url is null or not security.url_on_provider_sites(v_url, i.provider_id) then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:NOT_PROVIDER_SITE: award_url is the award''s own page on the provider''s site');
  end if;
  v_norm := security.scholarship_url_norm(v_url);
  -- each named quote is a proof on the award page's stored copy (one copy for the whole package)
  for p in select n, x.* from generate_series(0, coalesce(jsonb_array_length(i.candidate->'proof'), 0) - 1) n cross join lateral security.gdam_proof_v1(i.candidate, p_proofs, n) x loop
    continue when security.structured_intake_url_v1(p.final_url) <> security.structured_intake_url_v1(v_url);
    if v_ev is null then v_ev := p.evidence_id; end if;
    continue when p.evidence_id <> v_ev;
    v_all := v_all || ' ' || p.quote;
    if p.n = (f->>'name_q')::int then q_name := p.quote; end if;
    if p.n = (f->>'audience_q')::int then q_aud := p.quote; end if;
    if p.n = (f->>'offered_q')::int then q_off := p.quote; end if;
    if p.n = (f->>'value_q')::int then q_val := p.quote; end if;
    if p.n = (f->>'dates_q')::int then q_dates := p.quote; end if;
    if p.n = (f->>'levels_q')::int then q_lvl := p.quote; end if;
  end loop;
  if v_ev is null then return jsonb_build_object('status', 'held', 'reason', 'HELD:NO_AWARD_PAGE_PROOF: no quote is proved on the award page''s stored copy'); end if;
  -- the checks, each on its own proved quote
  k_name := security.gdam_printed_v1(q_name, v_name);
  k_aud := coalesce(f->>'audience', '') in ('international', 'both') and q_aud is distinct from q_name
           and q_aud ~* '\m(international|overseas)\s+(students?|applicants?|candidates?)\M|open to (all )?(international|overseas)|\mstudent visa'
           and q_aud !~* '(not|n''t)\s+(valid|available|eligible|open|applicable|offered)\s+(to|for)\s+(international|overseas)|international students are (not eligible|ineligible)|excludes? international|domestic (students )?only|only open to domestic';
  v_withdraw := coalesce(f->>'offered', 'yes') = 'no';
  k_off := case when v_withdraw then q_off ~* '\m(no longer (offered|available|eligible)|discontinued|has been (withdrawn|discontinued)|will not be offered|ended in [0-9]{4}|ceased)\M'
                else coalesce(f->>'offered', 'yes') = 'yes' end;
  if jsonb_typeof(f->'value') = 'object' then
    if f->'value'->>'kind' = 'fixed_amount' and jsonb_typeof(f->'value'->'amount') = 'number' then
      v_amount := (f->'value'->>'amount')::numeric;
      k_val := exists (select 1 from regexp_matches(replace(coalesce(q_val, ''), ',', ''), '(?:A\$|AU\$|AUD\s?|NZ\$|NZD\s?|CA\$|C\$|CAD\s?|US\$|USD\s?|\$|£|€)\s?([0-9]+(\.[0-9]+)?)', 'g') m where m[1]::numeric = v_amount);
      v_max := k_val and q_val ~* '(up to|a maximum of|maximum (of )?|not exceeding|no more than|capped at)\s*(the value of\s*|a total of\s*)?(A\$|AU\$|AUD\s?|\$)';
    elsif f->'value'->>'kind' = 'percentage' and jsonb_typeof(f->'value'->'percentage') = 'number' then
      k_val := exists (select 1 from regexp_matches(coalesce(q_val, ''), '([0-9]+(\.[0-9]+)?)\s?(%|per cent|percent)', 'g') m where m[1]::numeric = (f->'value'->>'percentage')::numeric);
    elsif f->'value'->>'kind' = 'full_tuition' then
      k_val := q_val ~* '(full|100\s?%|100 per cent)\s+(tuition|course fees?)';
    else k_val := false; end if;
    if not k_val then return jsonb_build_object('status', 'held', 'reason', 'HELD:VALUE_NOT_IN_QUOTE: the stated value is not printed in its proved quote'); end if;
  end if;
  if (f->>'close_date') is not null then
    if (f->>'close_date') !~ '^\d{4}-\d{2}-\d{2}$' then return jsonb_build_object('status', 'held', 'reason', 'HELD:FACTS: close_date is a full date (YYYY-MM-DD)'); end if;
    v_close := (f->>'close_date')::date;
    k_dates := security.gdam_printed_v1(q_dates, to_char(v_close, 'FMDD FMMonth YYYY')) or security.gdam_printed_v1(q_dates, to_char(v_close, 'FMMonth FMDD, YYYY'))
               or security.gdam_printed_v1(q_dates, to_char(v_close, 'FMDD/MM/YYYY')) or security.gdam_printed_v1(q_dates, to_char(v_close, 'DD/MM/YYYY'))
               or security.gdam_printed_v1(q_dates, to_char(v_close, 'YYYY-MM-DD'));
    if not k_dates then return jsonb_build_object('status', 'held', 'reason', 'HELD:EDITION: the close date is not printed in its proved quote'); end if;
    if not v_withdraw and v_close < v_today then return jsonb_build_object('status', 'held', 'reason', 'HELD:EDITION: the application round closed ' || v_close); end if;
  end if;
  if jsonb_typeof(f->'levels') = 'array' and jsonb_array_length(f->'levels') > 0 then
    k_lvl := not exists (select 1 from jsonb_array_elements_text(f->'levels') l where not security.gdam_printed_v1(q_lvl, l));
    if not k_lvl then return jsonb_build_object('status', 'held', 'reason', 'HELD:LEVELS_NOT_IN_QUOTE: a stated study level is not printed in its proved quote'); end if;
  end if;
  for t in select jsonb_array_elements_text(coalesce(f->'courses', '[]'::jsonb)) loop
    if security.gdam_printed_v1(v_all, t) then v_found := v_found || t; else v_missing := v_missing || t; end if;
  end loop;
  if cardinality(v_missing) > 0 then return jsonb_build_object('status', 'held', 'reason', 'HELD:COURSE_NOT_IN_QUOTE: ' || array_to_string(v_missing, '; ')); end if;
  -- the award: an admitted scholarship of this page, else an open page candidate of the provider at this address
  select sp.scholarship_id into v_sid from pipeline.scholarship_pages sp join scholarship.scholarships s on s.id = sp.scholarship_id
   where s.provider_id = i.provider_id and s.lifecycle_status = 'active' and security.scholarship_url_norm(coalesce(sp.final_url, sp.url)) = v_norm limit 1;
  if v_sid is null then
    if v_withdraw then return jsonb_build_object('status', 'held', 'reason', 'HELD:NOT_HELD: no admitted award of this page to withdraw'); end if;
    select c.id into v_cid from pipeline.scholarship_page_candidates c
     where c.provider_id = i.provider_id and c.url_norm = v_norm and c.admitted_scholarship_id is null and c.matched_scholarship_id is null order by c.found_at desc limit 1;
    if v_cid is null then return jsonb_build_object('status', 'held', 'reason', 'HELD:NO_CANDIDATE: the award page is not a discovered page candidate of the provider (discovery finds it first)'); end if;
  end if;
  -- an admitted award is the same award: its held title (S3 N05: another award's name on this page holds)
  if v_sid is not null then
    declare s_cur record;
    begin
      select s.name into s_cur from scholarship.scholarships s where s.id = v_sid;
      if scholarship.normalise_title(s_cur.name) <> scholarship.normalise_title(v_name) then
        return jsonb_build_object('status', 'held', 'reason', 'HELD:IDENTITY: the package names ' || v_name || ', the award at this page is ' || s_cur.name, 'scholarship_id', v_sid);
      end if;
    end;
  end if;
  -- the writer acts only on what is proved: a new or re-applied award needs its title and international audience; a withdrawal needs its words
  if v_withdraw and not k_off then return jsonb_build_object('status', 'held', 'reason', 'HELD:WITHDRAWAL_NOT_PROVED: no proved quote says the award is no longer offered'); end if;
  if not v_withdraw and not (k_name and k_aud) then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:' || case when not k_name then 'NAME_NOT_IN_QUOTE: the award title is not printed in its proved quote'
                                                                      else 'AUDIENCE: no proved quote opens the award to international students, or a quote excludes them' end);
  end if;
  -- an admitted award keeps what its page facts already hold and this package does not restate (value, dates, levels, named courses): the lifecycle
  -- writer rebuilds the page facts from the answer, so an omitted fact would otherwise clear a proved value or remove the award's course links
  a_value := case when k_val then (f->'value') || jsonb_build_object('quote', q_val) end;
  a_levels := case when k_lvl then f->'levels' else '[]'::jsonb end; a_lq := case when k_lvl then q_lvl end;
  a_close := case when k_dates then f->>'close_date' end; a_dq := q_dates;
  a_open := case when (f->>'open_date') ~ '^\d{4}-\d{2}-\d{2}$' and security.gdam_printed_v1(q_dates, to_char((f->>'open_date')::date, 'FMDD FMMonth YYYY')) then f->>'open_date' end;
  v_courses := to_jsonb(v_found);
  if v_sid is not null and not v_withdraw then
    select coalesce(sp.facts, '{}'::jsonb) into v_old from pipeline.scholarship_pages sp where sp.scholarship_id = v_sid limit 1;
    if a_value is null and jsonb_typeof(v_old->'value') = 'object' then
      a_value := case v_old->'value'->>'type'
        when 'fixed_amount' then jsonb_build_object('kind', 'fixed_amount', 'amount', (v_old->'value'->>'amount')::numeric, 'currency', v_old->'value'->>'currency', 'quote', v_old->'value'->>'context')
        when 'percentage' then jsonb_build_object('kind', 'percentage', 'percentage', (v_old->'value'->>'percentage')::numeric, 'quote', v_old->'value'->>'context')
        when 'ambiguous' then jsonb_build_object('kind', 'tiers', 'quote', v_old->'value'->>'context', 'tiers',
               coalesce((select jsonb_agg(jsonb_build_object('amount', x)) from jsonb_array_elements(coalesce(v_old->'value'->'amounts', '[]'::jsonb)) x), '[]'::jsonb)
               || coalesce((select jsonb_agg(jsonb_build_object('percentage', x)) from jsonb_array_elements(coalesce(v_old->'value'->'percentages', '[]'::jsonb)) x), '[]'::jsonb)) end;
      if a_value is not null then v_carry := v_carry || 'value'::text; end if;
    end if;
    if a_close is null and (v_old->'dates'->'close'->>'date') is not null then a_close := v_old->'dates'->'close'->>'date'; a_dq := coalesce(v_old->'dates'->'close'->>'text', a_dq); v_carry := v_carry || 'close_date'::text; end if;
    if a_open is null and (v_old->'dates'->'open'->>'date') is not null then a_open := v_old->'dates'->'open'->>'date'; v_carry := v_carry || 'open_date'::text; end if;
    if not coalesce(k_lvl, false) and jsonb_array_length(coalesce(v_old->'levels', '[]'::jsonb)) > 0 then a_levels := v_old->'levels'; a_lq := v_old->>'levels_text'; v_carry := v_carry || 'levels'::text; end if;
    if jsonb_array_length(coalesce(v_old->'named_courses'->'titles', '[]'::jsonb)) > 0 then
      v_courses := (select jsonb_agg(distinct x) from (select jsonb_array_elements_text(v_courses) x union select t->>'title' from jsonb_array_elements(v_old->'named_courses'->'titles') t) z);
      v_carry := v_carry || 'named_courses'::text;
    end if;
  end if;
  -- the value the writer would act on (proved here, or carried from the page facts) must equal the held value; a difference is a conflict for a person,
  -- never a silent correction (S3 N10: Federation 2027 Global Achiever page 15% against a held 100% maximum)
  if v_sid is not null and not v_withdraw and a_value is not null then
    declare s_cur record;
    begin
      select s.award_value_type, s.award_amount, s.award_percentage, s.award_currency_code, s.publication_status into s_cur from scholarship.scholarships s where s.id = v_sid;
      if s_cur.award_value_type is not null and (
           (a_value->>'kind' in ('percentage', 'full_tuition')) <> (s_cur.award_value_type = 'percentage')
           or (a_value->>'kind' = 'tiers') <> (s_cur.award_value_type = 'ambiguous')
           or (a_value->>'kind' = 'percentage' and s_cur.award_percentage is distinct from (a_value->>'percentage')::numeric)
           or (a_value->>'kind' = 'full_tuition' and s_cur.award_percentage is distinct from 100)
           or (a_value->>'kind' = 'fixed_amount' and (s_cur.award_amount is distinct from (a_value->>'amount')::numeric
                                                     or coalesce(s_cur.award_currency_code, a_value->>'currency') is distinct from coalesce(a_value->>'currency', s_cur.award_currency_code)))) then
        return jsonb_build_object('status', 'held', 'scholarship_id', v_sid, 'reason', 'HELD:VALUE_CONFLICT: the ' || case when 'value' = any (v_carry) then 'page-facts' else 'proved' end
          || ' value (' || (a_value - 'quote')::text || ') differs from the held value (' || coalesce(s_cur.award_value_type, '') || ' '
          || coalesce(s_cur.award_percentage::text || '%', s_cur.award_amount::text || ' ' || coalesce(s_cur.award_currency_code, ''), '') || ', ' || s_cur.publication_status || '); a person decides');
      end if;
    end;
  end if;
  select e.storage_path, e.content_hash into v_store, v_hash from pipeline.evidence_artifacts e where e.id = v_ev;
  if v_cid is not null then
    update pipeline.scholarship_page_candidates set storage_path = coalesce(v_store, storage_path), content_hash = coalesce(v_hash, content_hash),
           evidence_id = v_ev, final_url = coalesce(final_url, v_url), read_status = 'read', read_at = coalesce(read_at, now()) where id = v_cid;
  end if;
  insert into pipeline.scholarship_ai_extractions (model_code, model_identifier, prompt_version, run_kind, candidate_id, scholarship_id, provider_id, url, storage_path, content_hash,
                                                   evidence_id, answer, checks, verdict, cost_usd, tokens_in, tokens_out, seconds)
  values (v_x, 'gdam-sch-v1', 2, case when v_sid is null then 'admit' else 'reread' end, v_cid, v_sid, i.provider_id, v_url, v_store, v_hash, v_ev,
          jsonb_build_object('is_scholarship', true, 'single_scholarship', true, 'name', v_name, 'name_quote', q_name,
            'audience', case when k_aud then f->>'audience' end, 'audience_quote', q_aud, 'offered', case when v_withdraw then 'no' else 'yes' end, 'offered_quote', q_off,
            'value', a_value, 'open_date', a_open, 'close_date', a_close, 'dates_quote', a_dq, 'levels', a_levels, 'levels_quote', a_lq, 'courses', v_courses),
          jsonb_build_object('contract', 'gdam-sch-v1', 'name', k_name, 'audience', coalesce(k_aud, false), 'offered', coalesce(k_off, false), 'value', a_value is not null,
            'dates', a_close is not null or a_open is not null, 'levels', jsonb_array_length(coalesce(a_levels, '[]'::jsonb)) > 0, 'courses_found', coalesce(v_courses, '[]'::jsonb),
            'courses_not_found', '[]'::jsonb, 'value_is_maximum', v_max, 'carried_from_page_facts', to_jsonb(v_carry)),
          'gdam', 0, 0, 0, 0)
  returning id into v_e;
  v_res := security.scholarship_ai_apply_v1(v_e);
  return jsonb_build_object('writer', 'security.scholarship_ai_apply_v1', 'extractor', v_x, 'evidence_id', v_ev, 'extraction_id', v_e, 'scholarship_id', coalesce(v_sid, (v_res->>'scholarship_id')::uuid),
    'candidate_id', v_cid, 'writer_result', v_res,
    'status', case when coalesce((v_res->>'admitted')::boolean, false) or coalesce((v_res->>'withdrawn')::boolean, false) or (v_sid is not null and not v_withdraw and v_res is not null) then 'admitted' else 'held' end,
    'reason', case when coalesce((v_res->>'admitted')::boolean, false) then 'ADMITTED: the award was admitted unpublished by the provider-page writer'
                   when coalesce((v_res->>'withdrawn')::boolean, false) then 'ADMITTED: the award was withdrawn by the lifecycle writer (no longer offered)'
                   when v_withdraw then 'HELD:WRITER: ' || coalesce(v_res->>'reason', 'not withdrawn')
                   when v_sid is not null then 'ADMITTED: the admitted award was re-applied from the proved facts (value, dates, levels, named courses)'
                   else 'HELD:WRITER: ' || coalesce(v_res->>'reason', array_to_string(array(select jsonb_array_elements_text(coalesce(v_res->'reasons', '[]'::jsonb))), ', ')) end);
end $f$;
revoke all on function security.gdam_scholarship_admit_v1(uuid, jsonb) from public, anon, authenticated;
comment on function security.gdam_scholarship_admit_v1(uuid, jsonb) is 'CF-247 s1403: GDAM scholarship adapter to the existing lifecycle writer security.scholarship_ai_apply_v1 (admit through the page candidate, re-apply, withdraw); every fact checked on its own proved quote of the award page''s stored copy; publication stays with the Platform Admin.';

-- Wiring for S1-Build (not done here: security.structured_intake_record_v1 is S1-Build's shared function):
--   aer branch, before HELD:SCOPE:  if i.scope = 'provider_minimum' then v_fa := security.gdam_entry_matrix_admit_v1(i.id, v_proofs); v_status := v_fa->>'status'; v_reason := v_fa->>'reason'; ...
--   scholarship branch:              v_fa := security.gdam_scholarship_admit_v1(i.id, v_proofs); v_status := v_fa->>'status'; v_reason := v_fa->>'reason'; (replaces HELD:SCHOLARSHIP)


