-- CF-247 s1825 (S2-Dev-B, 8 Dec 2026; COORD-20261208-430 follow-on, S2-Adapters-20261208-061): the qualification sample check
--   security.mapping_sample_row_rule_v1 proved a fee's year only by the year printed in the fee quote, while admission (security.d74_fee_proofs_v1)
--   proves it from the fees reader rule year_sources (quote, url_path, page_heading, calendar_edition) through security.d74_year_source_v1. So a
--   university whose year is in the page address or a heading (Adelaide url_path) could be admitted but never qualify. The sample check now proves
--   the year exactly as admission does (same function, same rule, the page's address and stored text). Guarded edit (md5 pre-check).
--   The period and basis rules were already shared (s1811). UTS's "first_year" period and Macquarie's page-selector year are rule values for COORD.
-- Replaces: nothing.
-- Retires: nothing.
-- G1: no job. G2: no new value (the existing fees.year_sources rule). G3: no consumer object. Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $edit$
declare
  v_sig regprocedure := 'security.mapping_sample_row_rule_v1(uuid,uuid,integer,jsonb,jsonb)'::regprocedure;
  v_def text := pg_get_functiondef('security.mapping_sample_row_rule_v1(uuid,uuid,integer,jsonb,jsonb)'::regprocedure);
  e record;
begin
  if md5((select prosrc from pg_proc where oid = v_sig)) <> '65eaa39c9a1ee7ba813c650af4e94a3a' then
    raise exception 's1825: security.mapping_sample_row_rule_v1 is not the body this change was written for';
  end if;
  for e in select * from (values
    (1, $a$  v_foreign_rx text := security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'foreign_currency_codes', null), 'literal_words');$a$,
        $a$  v_foreign_rx text := security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'foreign_currency_codes', null), 'literal_words');
  v_year_sources jsonb := security.reader_rule_v1(p_provider, 'fees', 'year_sources', null);  -- s1825: the year is proved as admission proves it$a$),
    (2, $a$           t.t
      from pipeline.reader_job_item_results res$a$,
        $a$           t.t, (select ea.source_url from pipeline.evidence_artifacts ea where ea.id = res.evidence_id) url
      from pipeline.reader_job_item_results res$a$),
    (3, $a$        when f.y is distinct from p_year::text or not coalesce(f.q ~ ('(^|[^0-9])' || p_year || '([^0-9]|$)'), false) then 'target_year_unproved'$a$,
        $a$        when f.y is distinct from p_year::text or security.d74_year_source_v1(p_provider, p_year, v_year_sources, f.q, f.url, f.t) is null then 'target_year_unproved'  -- s1825$a$)
  ) x(n, a, b) order by n loop
    if (length(v_def) - length(replace(v_def, e.a, ''))) / length(e.a) <> 1 then raise exception 's1825: anchor % not found exactly once', e.n; end if;
    v_def := replace(v_def, e.a, e.b);
  end loop;
  execute v_def;
  if position('d74_year_source_v1' in pg_get_functiondef(v_sig)) = 0 then raise exception 's1825: edit not applied'; end if;
end $edit$;
