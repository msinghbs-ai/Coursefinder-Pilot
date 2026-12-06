-- CF-247 s1748 (FI-110, COORD-20261207-327 and -329 (a), (b); D74 row-level admission): exact forms only, no rule loosened.
--   (a) The intake date proof also reads an abbreviated month, and every form is matched as a whole date.
--   UQ prints "Semester 1 (22 Feb, 2027)", Newcastle "Semester 1 — 22 Feb 2027" and Torrens "11 Jan 2027". The D74 intake proof only
--   rendered the read date as "22 February 2027", "09 February 2027" or "February 22, 2027", so these rows were held DATE_NOT_IN_QUOTE although
--   the quote prints the exact date (live: UQ 214, Newcastle 139, Torrens 83, UQ College 9 rows on 6 Dec).
--   security.d74_date_in_quote_v1(quote, date) renders the read date in five exact forms: the three existing ones, plus "22 Feb 2027" and
--   "09 Feb 2027" (English three-letter month). Commas and runs of spaces are ignored, as security.gdam_printed_v1 already does. Each form must
--   stand as a whole date in the quote: no digit or letter directly before or after it. So "1 Feb 2027" no longer matches inside
--   "11 Feb 2027". The old substring check allowed that for the full-month forms too; this tightens it.
--   Quote identity is unchanged. The quote must still be printed on the stored page (QUOTE_NOT_ON_PAGE runs first) and must print the read
--   date exactly. No day is inferred and no month alone proves a date: Rule B and its calendar route are untouched.
--   (b) The fee proof also reads "AU$" as the Australian dollar mark. VU prints "AU$19,500 per semester" and RMIT "AU$48,960 (2027 annual)",
--   so all 74 AUD_VALUE_NOT_IN_QUOTE holds on 7 Dec (VU 40, RMIT 34) were the "AU$" mark. "AUD", "A$" and a bare "$" not after a letter
--   were already read. The amount must still be the exact quoted amount, and the basis, year, view and band checks that follow are
--   unchanged. So VU's per-semester amounts stay held as FEE_BASIS_UNPROVED, and so do RMIT's "total" amounts.
--   Rows held only for these reasons, whose quote now proves the value, are queued once for re-evaluation on the existing retained-row
--   recheck path. It needs an active official link at the exact retained URL and re-proves only those rows in the next intake batch for
--   their job. Nothing is admitted by this migration.
-- Replaces: the three-form substring date check in security.d74_intake_proofs_v1, and the currency-mark pattern of the AUD value check in
--           security.d74_fee_proofs_v1 (by one exact replacement each, found once).
-- Retires: DATE_NOT_IN_QUOTE holds for quotes that print the read date with an abbreviated month; AUD_VALUE_NOT_IN_QUOTE holds for "AU$".
-- One new function; two exact replacements. No table, column, setting, job or schedule. Validator fingerprint unchanged. Nothing dropped or deleted. Consumer APIs untouched (G3).

create function security.d74_date_in_quote_v1(p_quote text, p_date date)
returns boolean language sql immutable set search_path='' as $fn$
  select p_date is not null and coalesce(btrim(p_quote),'')<>'' and exists(
    select from unnest(array[
      to_char(p_date,'FMDD FMMonth YYYY'),
      to_char(p_date,'DD FMMonth YYYY'),
      to_char(p_date,'FMMonth FMDD YYYY'),
      to_char(p_date,'FMDD Mon YYYY'),
      to_char(p_date,'DD Mon YYYY')]) form
    where lower(regexp_replace(replace(p_quote,',',''),'\s+',' ','g')) ~ ('(^|[^0-9a-z])'||lower(form)||'([^0-9a-z]|$)'))
$fn$;
comment on function security.d74_date_in_quote_v1(text,date) is
  'CF-247 s1748 (FI-110): true when the quote prints the date as a whole date in one of five exact forms (day, full or three-letter month, year; or month, day, year); commas and spacing ignored.';
revoke all on function security.d74_date_in_quote_v1(text,date) from public,anon,authenticated,service_role;

do $proof$
declare
  d text:=pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure);
  o text:=$o$      when not (coalesce(security.gdam_printed_v1(r.fact->>'quote',to_char(r.read_date,'FMDD FMMonth YYYY')),false)
        or coalesce(security.gdam_printed_v1(r.fact->>'quote',to_char(r.read_date,'DD FMMonth YYYY')),false)
        or coalesce(security.gdam_printed_v1(r.fact->>'quote',to_char(r.read_date,'FMMonth FMDD, YYYY')),false))
        then 'DATE_NOT_IN_QUOTE'$o$;
  n text:=$n$      when not coalesce(security.d74_date_in_quote_v1(r.fact->>'quote',r.read_date),false)
        then 'DATE_NOT_IN_QUOTE'$n$;
begin
  if (length(d)-length(replace(d,o,'')))/length(o)<>1 then
    raise exception 's1748: the D74 intake date check is not the expected three-form check';
  end if;
  execute replace(d,o,n);
end $proof$;

do $fee$
declare
  d text:=pg_get_functiondef('security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure);
  o text:=$o$('(\mAUD\M[[:space:]]*[$]?[[:space:]]*|\mA[$][[:space:]]*|(?<![[:alpha:]])[$][[:space:]]*)'$o$;
  n text:=$n$('(\mAUD\M[[:space:]]*[$]?[[:space:]]*|\mAU?[$][[:space:]]*|(?<![[:alpha:]])[$][[:space:]]*)'$n$;
begin
  if (length(d)-length(replace(d,o,'')))/length(o)<>1 then
    raise exception 's1748: the D74 AUD value check is not the expected pattern';
  end if;
  execute replace(d,o,n);
end $fee$;

-- Re-evaluate, once, the rows whose latest disposition is DATE_NOT_IN_QUOTE and whose quote now proves the read date.
insert into pipeline.d74_official_link_rechecks
  (source_batch_id,provider_id,course_id,field,reporting_year,job_id,evidence_id,source_url,row_number,official_link_id,link_revision)
select distinct on (x.job_id,x.evidence_id,x.row_number)
  x.batch_id,x.provider_id,x.course_id,'intakes',x.reporting_year,x.job_id,x.evidence_id,e.source_url,x.row_number,l.id,
  security.d74_official_link_revision_v1(l.id,l.evidence_id)
from (
  select distinct on (b.job_id,d.evidence_id,d.row_number) d.batch_id,d.evidence_id,d.row_number,d.course_id,d.quote,d.reason,
    d.proposed_value,b.provider_id,b.job_id,b.reporting_year
  from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id=d.batch_id and b.field='intakes'
  order by b.job_id,d.evidence_id,d.row_number,b.created_at desc,b.id
) x
join pipeline.evidence_artifacts e on e.id=x.evidence_id
join catalogue.course_links l on l.course_id=x.course_id and l.url=e.source_url and l.status='active'
  and l.link_type in ('official_course','official')
where x.reason='DATE_NOT_IN_QUOTE'
  and pg_input_is_valid(x.proposed_value->>'start_date','date')
  and security.d74_date_in_quote_v1(x.quote,(x.proposed_value->>'start_date')::date)
order by x.job_id,x.evidence_id,x.row_number,l.updated_at desc nulls last,l.id
on conflict do nothing;

-- Re-evaluate, once, the fee rows whose latest disposition is AUD_VALUE_NOT_IN_QUOTE and whose quote carries the "AU$" mark.
insert into pipeline.d74_official_link_rechecks
  (source_batch_id,provider_id,course_id,field,reporting_year,job_id,evidence_id,source_url,row_number,official_link_id,link_revision)
select distinct on (x.job_id,x.evidence_id,x.row_number)
  x.batch_id,x.provider_id,x.course_id,'fees',x.reporting_year,x.job_id,x.evidence_id,e.source_url,x.row_number,l.id,
  security.d74_official_link_revision_v1(l.id,l.evidence_id)
from (
  select distinct on (b.job_id,d.evidence_id,d.row_number) d.batch_id,d.evidence_id,d.row_number,d.course_id,d.quote,d.reason,
    b.provider_id,b.job_id,b.reporting_year
  from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id=d.batch_id and b.field='fees'
  order by b.job_id,d.evidence_id,d.row_number,b.created_at desc,b.id
) x
join pipeline.evidence_artifacts e on e.id=x.evidence_id
join catalogue.course_links l on l.course_id=x.course_id and l.url=e.source_url and l.status='active'
  and l.link_type in ('official_course','official')
where x.reason='AUD_VALUE_NOT_IN_QUOTE' and x.quote ~ '\mAU[$]'
order by x.job_id,x.evidence_id,x.row_number,l.updated_at desc nulls last,l.id
on conflict do nothing;

comment on table pipeline.d74_official_link_rechecks is
  'Exact D74 source rows re-evaluated on the retained-row recheck path: when their official link changes, or once after a proof-rule correction (s1748), retaining the original and recheck batches.';
