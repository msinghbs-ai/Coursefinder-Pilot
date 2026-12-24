-- CF-247 s2169 Engine-EvidenceRefresh (approved by name 21 Dec 2026 13:37): a value row and a fee work row follow a newer readable stored copy of
-- the same registered address; the stored object is read back at that write (COORD-S1 release 159 item 3, release 158 item 4, 24 Dec 2026 16:33).
--   * Gap (read live 24 Dec 2026 16:20 to 17:40 AEDT). Every course fee row keeps the copy it was first written from: security.svc_fee_schedule_apply_verified_v1
--     writes only courses with no active fee of the year, so a re-read of a newer copy of the same list with an unchanged amount writes nothing and the
--     row's evidence never moves. The phase 4 set pins each course to the newest copy linked to it, so 165 course entities stay on 3 Dec Markdown
--     copies of registered fee lists whose stored object is gone (and 1 on an unreadable PDF), and a recapture cannot replace them. A fee work row keeps
--     the copy it paired by id and hash (security.brain_fee_schedule_step_v1), so a paired copy with no stored object, or in a form other than the
--     registration's, is never replaced by a newer readable copy. Evidence rows were written on 3 Dec with a storage path and no stored object.
--   * Fix:
--       - security.evidence_object_readback_v1(evidence): null when the copy reads back (a 64-hex content hash, a storage path, and a current object of
--         that name in the evidence bucket with a size above zero); otherwise the reason (EVIDENCE_NOT_FOUND, EVIDENCE_HASH_INVALID,
--         EVIDENCE_PATH_MISSING, EVIDENCE_OBJECT_MISSING, EVIDENCE_OBJECT_EMPTY).
--       - security.fee_schedule_copy_form_ok_v1(format, mime): the registration's own form (html: text/html; otherwise application/pdf), the s1993 order
--         of brain_fee_schedule_step_v1 as a test.
--       - security.svc_fee_schedule_apply_verified_v1: unchanged for the rows it writes (courses with no active fee of this year or a later one). A
--         course whose active fee of this year holds the value the newer copy prints (same amount, the basis this route writes, AUD, international),
--         from an older copy of the same registered address, keeps its value and moves its evidence_id to this copy; the evidence links follow
--         through the existing trigger (evidence_entity_links_sync). Only when this copy reads back and is in the registration's form, and no held
--         fees golden page covers the university (GOLDEN_PAGE_HOLD: refused, never forced); not for a course listed with two amounts, a locked or
--         out-of-scope course (as for writes), or a governed write without the course's claim. One evidence_refresh_v1 receipt per row (fill false,
--         value_changed false), never a pilot_write_v1 fill (the downstream and priority triggers fire only on pilot_write_v1). An older copy left
--         backing nothing (no evidence link) is closed (valid_to, metadata closed_by and superseded_by; release 105 B2), never deleted; its retention
--         stays security.retention_evidence_candidates_v1 (B5, switched on by the Platform Admin). The answer carries evidence_refresh (moved,
--         receipts, closed, refused).
--       - security.brain_fee_schedule_step_v1: at the first action of the chain (year_context_read), a work row whose paired copy does not read back,
--         or whose hash, address or form is not the registration's, or that has a newer copy of the address in the registration's form that reads
--         back, re-pairs to the newest such copy and starts again from the year read (fee_work_repair_v1 receipt). Never after an apply, while a
--         request is unanswered, when the gap pins a hash, or for a restricted registration (s2026). A copy that does not read back is never handed
--         to the worker.
--   * Live definitions edited (read 24 Dec 2026 17:30 AEDT; the migration stops if either differs):
--       public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)   definition md5 e037c022aff5493dbabe8530f9c14f11
--       security.brain_fee_schedule_step_v1(bigint,text)                                    definition md5 f136fc3b49b2148874a286cc8c888ffc
-- No catalogue value: no university, address, course code, amount, date or year in this file. G3 untouched (the consumer surface reads values, and
-- no value changes; no consumer function or relation is edited). Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: the fee writer's silence on an unchanged amount read from a newer copy, and the fee step's fixed pairing to the first copy
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2169-evidence-refresh-fee-copies-contract.spec.mjs; rolled-back database test supabase/tests/s2169_evidence_refresh_fee_copies.sql

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) <> 'e037c022aff5493dbabe8530f9c14f11' then
    raise exception 's2169 pre-flight: public.svc_fee_schedule_apply_verified_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure)) <> 'f136fc3b49b2148874a286cc8c888ffc' then
    raise exception 's2169 pre-flight: security.brain_fee_schedule_step_v1 differs from the definition read'; end if;
end $pre$;

create or replace function security.evidence_object_readback_v1(p_evidence_id uuid) returns text
language sql stable security definer set search_path to '' as $f$
  -- CF-247 s2169: the stored copy reads back when its object is present in the evidence bucket (current version, not a delete marker, size above zero)
  select case when e.id is null then 'EVIDENCE_NOT_FOUND'
              when coalesce(e.content_hash, '') !~ '^[0-9a-f]{64}$' then 'EVIDENCE_HASH_INVALID'
              when nullif(btrim(coalesce(e.storage_path, '')), '') is null then 'EVIDENCE_PATH_MISSING'
              when o.id is null then 'EVIDENCE_OBJECT_MISSING'
              when coalesce(case when o.metadata->>'size' ~ '^[0-9]+$' then (o.metadata->>'size')::bigint end, 0) <= 0 then 'EVIDENCE_OBJECT_EMPTY' end
    from (select p_evidence_id id) k
    left join pipeline.evidence_artifacts e on e.id = k.id
    left join lateral (select x.id, x.metadata from storage.objects x
                        where x.bucket_id = 'evidence' and x.name = e.storage_path and x.archived_at is null and not coalesce(x.is_delete_marker, false)
                        order by x.created_at desc limit 1) o on true
$f$;
revoke all on function security.evidence_object_readback_v1(uuid) from public, anon, authenticated;
comment on function security.evidence_object_readback_v1(uuid) is 'CF-247 s2169 Engine-EvidenceRefresh (release 158 item 4): null when the stored copy reads back (64-hex hash, storage path, a current object of that name in the evidence bucket with size above zero); otherwise the reason.';

create or replace function security.fee_schedule_copy_form_ok_v1(p_format text, p_mime text) returns boolean
language sql immutable set search_path to '' as $f$
  -- CF-247 s2169: the registration's own form, as the s1993 order of security.brain_fee_schedule_step_v1 reads it
  select case when coalesce(p_format, 'pdf') = 'html' then coalesce(p_mime, '') like 'text/html%' else coalesce(p_mime, '') = 'application/pdf' end
$f$;
revoke all on function security.fee_schedule_copy_form_ok_v1(text, text) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.svc_fee_schedule_apply_verified_v1(p_provider_cricos text, p_fee_year integer, p_schedule text, p_evidence_id uuid, p_sha256 text, p_year_context text, p_rows jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  reg pipeline.fee_schedule_registrations;
  retained pipeline.evidence_artifacts;
  fee_source pipeline.sources;
  native_result jsonb;
  eligible jsonb;
  written jsonb;
  courses uuid[];
  v_hdr_ok boolean := false;
  v_rules_digest text;  -- CF-247 s2042
  v_search_gate jsonb;  -- CF-247 s2066 Engine-FeeScheduleOpenSearchGate
  v_scope jsonb;  -- CF-247 s2024  -- v7.2 close item 3: the list's declared currency header is printed and names the currency
  v_bound jsonb;  -- CF-247 s2169 Engine-EvidenceRefresh: every bound, quoted, unlocked, in-scope row of this read
  v_basis text; v_refresh jsonb; v_refresh_problem text; v_moved jsonb; v_old uuid[]; v_closed integer := 0;  -- CF-247 s2169
begin
  if current_user<>'postgres' and coalesce(auth.role(),'')<>'service_role' then raise exception 'service_role required'; end if;
  select * into strict reg from pipeline.fee_schedule_registrations r
  where (r.schedule_key,r.fee_year,r.provider_cricos)=(p_schedule,p_fee_year,p_provider_cricos)
    and r.state='active' and not r.capture_only
    -- CF-247 s2021: an annual list as before; a first-year list only with basis and period both first_year
    and ((r.basis in ('annual','indicative_annual') and security.fee_schedule_period_v1(r) is distinct from 'first_year')
         or (r.basis = 'first_year' and security.fee_schedule_period_v1(r) = 'first_year')) for share;
  if p_sha256 !~ '^[0-9a-f]{64}$' or nullif(p_year_context,'') is null
    or not (p_year_context ~* '\minternational\M' and p_year_context ~* '\m(tuition|fees?)\M'
      and p_year_context ~ ('\m'||p_fee_year||'\M'))
    or jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'D-4: missing retained year, scope or parsed schedule rows';
  end if;

  -- The existing writer selects by provider CRICOS. Require that its qualified source is unique and exactly this URL.
  -- PR-A A9: the provider's own qualified list at the registration's address (a provider may register several lists)
  select s.* into strict fee_source from pipeline.sources s
  where s.source_type='provider_fee_schedule' and s.url=reg.url
    and s.provider_id in (select pr.provider_id from catalogue.provider_registrations pr where pr.status='active'
      and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code))=upper(btrim(p_provider_cricos)))
    and exists(select from pipeline.course_fact_source_qualifications q where q.source_id=s.id
      and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains));
  if fee_source.status<>'active' or fee_source.url is distinct from reg.url
    or security.provider_page_host_v1(fee_source.provider_id,reg.url) is distinct from 'own' then
    raise exception 'D-4: fee service source differs from the official registered URL';
  end if;
  -- CF-247 s2021: a first-year list: the effective fees.period_patterns for first_year (read now) must match the proved table heading
  if reg.basis = 'first_year' and not exists (
      select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(fee_source.provider_id, 'fees', 'period_patterns', null)) = 'array'
                                                 then security.reader_rule_v1(fee_source.provider_id, 'fees', 'period_patterns', null) else '[]'::jsonb end) e
       where btrim(split_part(e, '=', 1)) = 'first_year' and btrim(substr(e, strpos(e, '=') + 1)) <> ''
         and p_year_context ~* btrim(substr(e, strpos(e, '=') + 1))) then
    return jsonb_build_object('applied',0,'reason','FIRST_YEAR_PERIOD_UNPROVED');
  end if;
  -- CF-247 s2042: the fee-schedule Acceptance Rules the rows were read under must be the current ones (one digest on every row)
  select min(x->>'rules_digest') into v_rules_digest from jsonb_array_elements(p_rows) x
   having count(distinct x->>'rules_digest') = 1 and count(x->>'rules_digest') = count(*);
  if v_rules_digest is null then return jsonb_build_object('applied',0,'reason','FEE_RULES_DIGEST_MISSING'); end if;
  if v_rules_digest is distinct from security.fee_schedule_rules_digest_v1(fee_source.provider_id) then
    return jsonb_build_object('applied',0,'reason','FEE_RULES_CHANGED_SINCE_READ','rules_digest',v_rules_digest);
  end if;
  select * into strict retained from pipeline.evidence_artifacts e where e.id=p_evidence_id
    and e.content_hash=p_sha256 and e.storage_path is not null and e.source_url=reg.url
    and (e.entity_id=fee_source.provider_id or e.metadata->>'provider_id'=fee_source.provider_id::text
         or (e.entity_id is null and coalesce(e.metadata->>'provider_id','')='' and security.provider_page_host_v1(fee_source.provider_id,e.source_url)='own'));  -- s1993
  if not exists(select from pipeline.course_fact_source_qualifications q where q.source_id=fee_source.id
    and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains)
    and (
      (q.metadata->>'sha256'=p_sha256 and q.metadata->>'evidence_id'=retained.id::text
        and q.metadata->>'schedule_key'=p_schedule)
      or exists(select from pipeline.brain_fee_schedule_work w join pipeline.gap_register g on g.id=w.gap_id
        where g.state='open' and (w.provider_id,w.schedule_key,w.evidence_id,w.sha256)
          =(fee_source.provider_id,p_schedule,retained.id,p_sha256)
          and w.preview is not null and w.year_context=p_year_context
          and w.registration->'registered'='true'::jsonb and w.registration->>'qualification_id'=q.id::text)
    )) then
    return jsonb_build_object('applied',0,'reason','EXACT_SCHEDULE_QUALIFICATION_MISSING');
  end if;
  if security.pilot_write_validator_md5_v1() is distinct from (select q.validator_md5
      from pipeline.pilot_write_validator_qualifications q where q.verdict='pass' order by q.id desc limit 1) then
    return jsonb_build_object('applied',0,'reason','VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  -- CF-247 s2024 Engine-AuthorisedKeyScope: a restricted registration applies only listed keys under its current scope (never unrestricted)
  if reg.authorised_scope_required then
    v_scope := security.authorised_key_scope_check_v1(fee_source.provider_id, 'fees', 'fee_schedule:' || reg.schedule_key, retained.id, p_sha256);
    if v_scope->>'problem' is not null then return jsonb_build_object('applied',0,'reason',v_scope->>'problem'); end if;
  end if;
  perform pg_advisory_xact_lock(security.course_fee_writer_key_v1(fee_source.provider_id));

  -- v7.2 close item 3: a registration that declares bare amounts under a currency header reads a row's amount without "$" only when every row carries
  -- the header the reader found printed on the same stored document (amount_header), equal to the declared one, and it names the currency by the
  -- provider's reader rule fees.schedule_currency_header_patterns and names no foreign currency code
  v_hdr_ok := coalesce(reg.bare_amounts, false) and reg.amount_header_quote is not null
    and coalesce(security.fee_schedule_header_currency_ok_v1(fee_source.provider_id, reg.amount_header_quote,
          (select min(x->>'amount_header') from jsonb_array_elements(p_rows) x
            having count(distinct x->>'amount_header') = 1 and count(x->>'amount_header') = count(*))), false);
  with scoped as (  -- s1990: the codes other active registrations of this list and year list (each with its stated period)
    select coalesce(array_agg(distinct upper(btrim(k))), '{}'::text[]) codes
      from pipeline.fee_schedule_registrations o cross join lateral unnest(coalesce(o.codes, '{}'::text[])) k
     where o.schedule_key <> reg.schedule_key and o.state = 'active' and o.url = reg.url and o.fee_year = reg.fee_year
  ), inputs as (
    select x.course_cricos,x.title,x.amount,x.quote,
      x.amount printed_amount  -- PR-A A5: the amount is the printed one (never converted)
    from jsonb_to_recordset(p_rows) x(course_cricos text,title text,amount numeric,quote text) cross join scoped
    where x.course_cricos ~ '^[0-9]{6}[0-9A-Z]$' and x.amount>0 and x.amount<'Infinity'::numeric
      and (coalesce(cardinality(reg.codes),0)=0 or x.course_cricos=any(reg.codes))
      and not (coalesce(cardinality(reg.codes),0)=0 and x.course_cricos = any (scoped.codes))  -- s1990: that registration's row only
  ), uniquely_bound as (
    select i.course_cricos,i.title,i.amount,i.quote,i.printed_amount,(array_agg(distinct c.id))[1] course_id
    from inputs i join catalogue.course_registrations cr
      on lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=i.course_cricos
    join catalogue.courses c on c.id=cr.course_id and c.lifecycle_status='active' and c.provider_id=fee_source.provider_id
    group by i.course_cricos,i.title,i.amount,i.quote,i.printed_amount having count(distinct c.id)=1
  ), title_bound as (  -- s1990: a row with a blank CRICOS column binds by its exact title, unique among the university's active courses
    select ''::text course_cricos,x.title,x.amount,x.quote,x.amount printed_amount,(array_agg(c.id))[1] course_id
    from jsonb_to_recordset(p_rows) x(course_cricos text,title text,amount numeric,quote text)
    join catalogue.courses c on c.provider_id=fee_source.provider_id and c.lifecycle_status='active'
      and lower(regexp_replace(c.canonical_title,'[^[:alnum:]]','','g'))=lower(regexp_replace(coalesce(x.title,''),'[^[:alnum:]]','','g'))
    where nullif(btrim(coalesce(x.course_cricos,'')),'') is null and length(lower(regexp_replace(coalesce(x.title,''),'[^[:alnum:]]','','g')))>=8
      and x.amount>0 and x.amount<'Infinity'::numeric and coalesce(x.quote,'') !~ '\m[0-9]{6}[0-9A-Z]\M'
    group by x.title,x.amount,x.quote having count(*)=1
  ), title_scoped as (  -- s1990: the registration's code list, or for a general registration none another registration of the list lists
    select t.* from title_bound t cross join scoped
     where (coalesce(cardinality(reg.codes),0)=0
            and not exists (select from catalogue.course_registrations cr where cr.course_id=t.course_id and lower(cr.scheme)='cricos'
                             and upper(btrim(cr.registration_code)) = any (scoped.codes)))
        or exists (select from catalogue.course_registrations cr where cr.course_id=t.course_id and lower(cr.scheme)='cricos'
                    and upper(btrim(cr.registration_code)) = any (reg.codes))
  ), bound as (select * from uniquely_bound union all select * from title_scoped)
  select jsonb_agg(to_jsonb(x) order by x.course_cricos, x.title) into v_bound  -- CF-247 s2169: the bound rows first; eligible below
  from bound x
  where (x.course_cricos = '' or x.quote ~ ('\m'||x.course_cricos||'\M')) and (replace(x.quote,',','') ~
    ('[$][[:space:]]*'||security.fee_amount_forms_rx_v1(x.printed_amount,fee_source.provider_id))
    -- v7.2 close item 3: a bare amount standing alone, under the declared and printed currency header
    or (v_hdr_ok and replace(x.quote,',','') ~ ('(^|[^0-9.])'||security.fee_amount_forms_rx_v1(x.printed_amount,fee_source.provider_id))))
    and not exists(select from pipeline.manual_locks l where l.entity='course' and l.entity_id=x.course_id
      and l.field in ('fee','fees','tuition','course_fees'))
    and (v_scope is null or x.course_id::text in (select jsonb_array_elements_text(v_scope->'keys')))  /* CF-247 s2024: OUT_OF_AUTHORISED_SCOPE rows are never written */;
  -- CF-247 s2169: written, as before, only where the course has no active fee of this year or a later one
  select jsonb_agg(b.x order by b.x->>'course_cricos', b.x->>'title') into eligible from jsonb_array_elements(coalesce(v_bound, '[]'::jsonb)) b(x)
   where not exists(select from catalogue.course_fees f where f.course_id=(b.x->>'course_id')::uuid and f.status='active'
      and f.fee_type='provider_current_tuition' and f.audience='international' and f.fee_year>=p_fee_year);

  -- CF-247 s2169 Engine-EvidenceRefresh (COORD-S1 release 159 item 3, release 158 item 4): a course whose active fee of this year already holds the
  -- value this newer stored copy of the same registered address prints (same amount, the basis this route writes, AUD, international) keeps its
  -- value and moves its evidence to this copy; the evidence links follow through the existing trigger. Only when the copy reads back (its stored
  -- object is present), is in the registration's own form, and no held fees golden page covers the university; a course listed with two amounts,
  -- a governed write without the course's claim, or a fee whose copy is not an older one of this address is not moved. Its own receipt
  -- (evidence_refresh_v1, fill false), never a pilot_write_v1 fill. An older copy left backing nothing is closed (valid_to), never deleted.
  v_basis := case when security.fee_basis_family_v1(coalesce(security.fee_schedule_period_v1(reg),'year'))='annual' then 'annual'
    else security.fee_basis_family_v1(security.fee_schedule_period_v1(reg)) end;  -- the basis security.svc_fee_schedule_apply writes (s2021)
  v_refresh_problem := coalesce(security.evidence_object_readback_v1(retained.id),
    case when not security.fee_schedule_copy_form_ok_v1(reg.format, retained.mime_type) then 'EVIDENCE_FORM_NOT_REGISTERED' end,
    case when exists (select from pipeline.module_golden_pages g where g.retired_at is null and g.module = 'fees' and g.held
                       and g.provider_id = fee_source.provider_id) then 'GOLDEN_PAGE_HOLD' end);
  if v_refresh_problem is null then
    with one_amount as (
      select (b.x->>'course_id')::uuid course_id, min((b.x->>'printed_amount')::numeric) amount, min(b.x->>'quote') quote
        from jsonb_array_elements(coalesce(v_bound, '[]'::jsonb)) b(x)
       group by 1 having count(distinct (b.x->>'printed_amount')::numeric) = 1
    ), cand as (
      select distinct on (f.id) f.id, f.evidence_id old_evidence, o.quote
        from one_amount o
        join catalogue.course_fees f on f.course_id = o.course_id and f.status = 'active' and f.fee_type = 'provider_current_tuition'
         and f.audience = 'international' and f.currency_code = 'AUD' and f.fee_year = p_fee_year and f.amount = o.amount and f.basis = v_basis
         and f.evidence_id <> retained.id
        join pipeline.evidence_artifacts oe on oe.id = f.evidence_id and oe.source_url = reg.url and oe.captured_at < retained.captured_at
       where coalesce(current_setting('mdg.governed', true), '') <> 'on'
          or coalesce(nullif(current_setting('mdg.claims', true), '')::jsonb ? security.mdg_fence_key_v1(f.course_id, 'fees'), false)
       order by f.id
    ), moved as (
      update catalogue.course_fees f set evidence_id = retained.id, updated_at = now()
        from cand where f.id = cand.id and f.evidence_id = cand.old_evidence
      returning f.id, f.course_id, f.source_id, f.amount, f.fee_year, f.basis, cand.old_evidence, cand.quote
    ), receipts as (
      insert into pipeline.admin_control_events(area, action, target, detail)
      select 'fees', 'evidence_refresh_v1', m.id::text, jsonb_build_object('contract', 'evidence_refresh_v1', 'by', 'D74', 'method', 'schedule_verified',
        'table', 'catalogue.course_fees', 'row_id', m.id, 'provider_id', fee_source.provider_id, 'course_id', m.course_id, 'source_id', m.source_id,
        'schedule_source_id', fee_source.id, 'schedule', p_schedule, 'write', 'evidence_refresh', 'fill', false, 'value_changed', false,
        'quote', m.quote, 'year_context', p_year_context, 'rules_digest', v_rules_digest,
        'value', jsonb_build_object('amount', m.amount, 'fee_year', m.fee_year, 'basis', m.basis, 'currency_code', 'AUD', 'audience', 'international'),
        'before', jsonb_build_object('evidence_id', m.old_evidence), 'after', jsonb_build_object('evidence_id', retained.id),
        'evidence', jsonb_build_object('id', retained.id, 'sha256', p_sha256, 'url', reg.url, 'storage_path', retained.storage_path, 'read_back', 'object_present'))
        from moved m returning id, (detail#>>'{before,evidence_id}')::uuid old_evidence
    )
    select coalesce(jsonb_agg(r.id order by r.id), '[]'::jsonb), coalesce(array_agg(distinct r.old_evidence), '{}'::uuid[]) into v_moved, v_old from receipts r;
    update pipeline.evidence_artifacts e set valid_to = now(),
           metadata = coalesce(e.metadata, '{}'::jsonb) || jsonb_build_object('closed_by', 'evidence_refresh_v1', 'superseded_by', retained.id)
     where e.id = any (v_old) and e.valid_to is null
       and not exists (select from pipeline.evidence_entity_links l where l.evidence_id = e.id);
    get diagnostics v_closed = row_count;
  end if;
  v_refresh := jsonb_build_object('moved', jsonb_array_length(coalesce(v_moved, '[]'::jsonb)), 'receipts', coalesce(v_moved, '[]'::jsonb), 'closed', v_closed)
    || case when v_refresh_problem is not null then jsonb_build_object('refused', v_refresh_problem) else '{}'::jsonb end;

  if eligible is null then return jsonb_build_object('applied',0,'reason','NO_BLANK_OR_OLDER_VERIFIED_FEE_ROWS','evidence_refresh',v_refresh); end if;

  -- CF-247 s2026: the scope bound to the work at preview must still be the current one
  if v_scope is not null then
    if not exists (select from pipeline.brain_fee_schedule_work w where (w.provider_id, w.schedule_key, w.evidence_id, w.sha256) = (fee_source.provider_id, p_schedule, retained.id, p_sha256)
                   and w.authorised_scope->>'id' = v_scope->>'id' and w.authorised_scope->>'digest' = v_scope->>'digest') then
      return jsonb_build_object('applied',0,'reason','AUTHORISED_SCOPE_NOT_BOUND_AT_PREVIEW');
    end if;
    perform set_config('cf.authorised_scope_commit', (v_scope->>'id') || ':' || (v_scope->>'digest'), true);
  end if;
  native_result:=public.svc_fee_schedule_apply(p_provider_cricos,p_fee_year,retained.storage_path,reg.url,p_sha256,p_schedule,eligible);
  perform set_config('cf.authorised_scope_commit', '', true);  -- CF-247 s2026
  with admitted as (
    select distinct on (f.id) f.*,x.quote into_witness
    from jsonb_to_recordset(eligible) x(course_id uuid,amount numeric,quote text)
    join catalogue.course_fees f on f.course_id=x.course_id and f.source_id=fee_source.id and f.amount=x.amount
      and f.fee_year=p_fee_year and f.audience='international' and f.currency_code='AUD'
      and f.fee_type='provider_current_tuition' and f.status='active'
    join pipeline.evidence_artifacts e on e.id=f.evidence_id and e.content_hash=p_sha256
      and e.storage_path=retained.storage_path and e.source_url=reg.url
    order by f.id,x.quote
  ), receipts as (
    insert into pipeline.admin_control_events(area,action,target,detail)
    select 'fees','pilot_write_v1',f.id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
      'method','schedule_verified','table','catalogue.course_fees','row_id',f.id,'provider_id',fee_source.provider_id,
      'course_id',f.course_id,'source_id',f.source_id,'schedule',p_schedule,'write','insert',
      'quote',f.into_witness,'year_context',p_year_context,'authorised_scope',case when v_scope is not null then jsonb_build_object('id',v_scope->'id','digest',v_scope->>'digest','authority',v_scope->>'authority','config_digest',v_scope->>'config_digest') end,  /* CF-247 s2024 */'amount_header',case when v_hdr_ok then reg.amount_header_quote end,'rules_digest',v_rules_digest,  -- CF-247 s2042  -- v7.2 close item 3
      'after',jsonb_build_object('course_id',f.course_id,'fee_year',f.fee_year,'audience',f.audience,
        'fee_type',f.fee_type,'amount',f.amount,'basis',f.basis,'currency_code',f.currency_code,
        'status',f.status,'source_id',f.source_id,'evidence_id',f.evidence_id),
      'evidence',jsonb_build_object('id',f.evidence_id,'sha256',p_sha256,'url',reg.url,'storage_path',retained.storage_path))
    from admitted f returning id,(detail->>'course_id')::uuid course_id
  )
  select coalesce(jsonb_agg(r.id order by r.id),'[]'),array_agg(distinct r.course_id) into written,courses from receipts r;
  -- CF-247 s2066 Engine-FeeScheduleOpenSearchGate: the source's search gate opens on its first validated apply, then the written courses refresh
  -- CF-247 s2071 (PC AU53-36): the gate opens after each receipt's validation outcome (trigger fee_schedule_gate_on_validation), not at write time
  if cardinality(courses) > 0 then v_search_gate := jsonb_build_object('outcome', 'after_validation'); end if;
  return jsonb_build_object('applied',jsonb_array_length(written),'receipts',written,'native_result',native_result,'search_gate',v_search_gate,
    'authorised_scope',v_scope,'publication',case when cardinality(courses)>0 then security.gdam_publish_v1(courses,'courses','fees') end,
    'evidence_refresh',v_refresh);  -- CF-247 s2169
end $function$;

CREATE OR REPLACE FUNCTION security.brain_fee_schedule_step_v1(p_gap bigint, p_action text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  gap pipeline.gap_register;
  work pipeline.brain_fee_schedule_work;
  reg pipeline.fee_schedule_registrations;
  artifact pipeline.evidence_artifacts;
  response net._http_response;
  answer jsonb;
  mode text;
  requested bigint;
  candidates integer;
  year integer:=extract(year from (now() at time zone 'Australia/Melbourne'))::integer
    +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer;
  provider_code text;
  receipt bigint;
  total integer;
  checked integer;
  invalid integer;
  unresolved integer;
  reason text;
  v_scope_now jsonb;  -- CF-247 s2026
  v_paired pipeline.evidence_artifacts; v_newer pipeline.evidence_artifacts; v_pair_fault text;  -- CF-247 s2169
begin
  select * into strict gap from pipeline.gap_register g where g.id=p_gap and g.state='open'
    and g.provider_id is not null and g.scope_kind='university';
  if p_action not in ('year_context_read','schedule_preview','registration_row','schedule_apply') then
    raise exception 'D-4: unregistered fee schedule action';
  end if;
  insert into pipeline.brain_fee_schedule_work(gap_id,provider_id,reporting_year) values(p_gap,gap.provider_id,year)
  on conflict(gap_id) do nothing;
  select * into strict work from pipeline.brain_fee_schedule_work w where w.gap_id=p_gap for update;
  select count(distinct upper(btrim(r.registration_code))),min(upper(btrim(r.registration_code))) into candidates,provider_code
  from catalogue.provider_registrations r where r.provider_id=gap.provider_id and r.status='active'
    and lower(r.registration_scheme)='cricos';
  if candidates<>1 then
    return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'PROVIDER_CRICOS_UNPROVED');
  end if;
  select count(*) into candidates from pipeline.fee_schedule_registrations r
  where r.provider_cricos=provider_code and r.fee_year=work.reporting_year and r.state='active' and not r.capture_only
    and (coalesce(work.schedule_key,gap.evidence->>'schedule_key') is null
      or r.schedule_key=coalesce(work.schedule_key,gap.evidence->>'schedule_key'));
  if candidates<>1 then
    return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,
      case when candidates=0 then 'FEE_SCHEDULE_REGISTRATION_MISSING' else 'FEE_SCHEDULE_REGISTRATION_AMBIGUOUS' end);
  end if;
  select * into strict reg from pipeline.fee_schedule_registrations r
  where r.provider_cricos=provider_code and r.fee_year=work.reporting_year and r.state='active' and not r.capture_only
    and (coalesce(work.schedule_key,gap.evidence->>'schedule_key') is null
      or r.schedule_key=coalesce(work.schedule_key,gap.evidence->>'schedule_key'));
  if security.provider_page_host_v1(gap.provider_id,reg.url) is distinct from 'own' then
    return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'FEE_SCHEDULE_HOST_UNPROVED');
  end if;
  -- CF-247 s2169 Engine-EvidenceRefresh (COORD-S1 release 159 item 3): at the first action of the chain, a work row paired with a copy that does
  -- not read back (no stored object), whose hash, address or form is not the registration's, or that has a newer copy of the same registered
  -- address in its own form that reads back, re-pairs to the newest such copy and starts again from the year read (its year, preview and
  -- registration are the old copy's). Never after an apply, while a request is unanswered, when the gap pins a hash, or for a restricted
  -- registration (its scope is bound to the copy, s2026). Its own receipt (fee_work_repair_v1).
  if p_action='year_context_read' and work.evidence_id is not null and work.admission is null and gap.evidence->>'sha256' is null
     and not coalesce(reg.authorised_scope_required,false)
     and (work.request_id is null or exists (select from net._http_response n0 where n0.id = work.request_id)) then
    select e.* into v_paired from pipeline.evidence_artifacts e where e.id = work.evidence_id;
    v_pair_fault := coalesce(security.evidence_object_readback_v1(work.evidence_id),
      case when v_paired.content_hash is distinct from work.sha256 then 'EVIDENCE_HASH_CHANGED' end,
      case when v_paired.source_url is distinct from reg.url then 'EVIDENCE_ADDRESS_NOT_REGISTERED' end,
      case when not security.fee_schedule_copy_form_ok_v1(reg.format, v_paired.mime_type) then 'EVIDENCE_FORM_NOT_REGISTERED' end);
    select e.* into v_newer from pipeline.evidence_artifacts e
    where (e.entity_id=gap.provider_id or e.metadata->>'provider_id'=gap.provider_id::text
         -- s1993: a copy of the registered address with no university tag, on the university's own host
         or (e.entity_id is null and coalesce(e.metadata->>'provider_id','')='' and security.provider_page_host_v1(gap.provider_id,e.source_url)='own'))
      and e.source_url=reg.url and e.id<>work.evidence_id and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
      and security.fee_schedule_copy_form_ok_v1(reg.format, e.mime_type) and security.evidence_object_readback_v1(e.id) is null
      and (v_pair_fault is not null or e.captured_at > v_paired.captured_at)
    order by e.captured_at desc, e.id limit 1;
    if v_newer.id is not null then
      update pipeline.brain_fee_schedule_work set evidence_id=v_newer.id, sha256=v_newer.content_hash, year_context=null, preview=null,
        registration=null, request_action=null, request_id=null, lost_retry_of=null, updated_at=now() where gap_id=p_gap;
      insert into pipeline.admin_control_events(area,action,target,detail)
      values ('fees','fee_work_repair_v1',p_gap::text,jsonb_build_object('contract','fee_work_repair_v1','gap_id',p_gap,'provider_id',gap.provider_id,
        'schedule',reg.schedule_key,'before',jsonb_build_object('evidence_id',v_paired.id,'sha256',work.sha256,'fault',v_pair_fault),
        'after',jsonb_build_object('evidence_id',v_newer.id,'sha256',v_newer.content_hash,'captured_at',v_newer.captured_at,'read_back','object_present')));
      select * into strict work from pipeline.brain_fee_schedule_work w where w.gap_id=p_gap for update;
    end if;
  end if;
  select e.* into artifact from pipeline.evidence_artifacts e
  where (e.entity_id=gap.provider_id or e.metadata->>'provider_id'=gap.provider_id::text
         -- s1993: a copy of the registered address with no university tag, on the university's own host
         or (e.entity_id is null and coalesce(e.metadata->>'provider_id','')='' and security.provider_page_host_v1(gap.provider_id,e.source_url)='own'))
    and e.source_url=reg.url and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
    and security.evidence_object_readback_v1(e.id) is null  -- CF-247 s2169: a copy whose stored object is gone is never handed to the worker
    and (work.evidence_id is null or (e.id,e.content_hash)=(work.evidence_id,work.sha256))
    and (gap.evidence->>'sha256' is null or e.content_hash=gap.evidence->>'sha256')
  order by (case when coalesce(reg.format,'pdf')='html' then coalesce(e.mime_type,'') like 'text/html%'
                 else coalesce(e.mime_type,'')='application/pdf' end) desc,  -- s1993: the registration's own form first
           e.captured_at desc,e.id limit 1;
  -- CF-247 s2024: a restricted registration is dispatched (preview, retry or apply) only under its current scope for this pinned copy
  if reg.authorised_scope_required and artifact.id is not null then
    reason := security.authorised_key_scope_check_v1(gap.provider_id, 'fees', 'fee_schedule:' || reg.schedule_key, artifact.id, artifact.content_hash)->>'problem';
    if reason is not null then return security.brain_fee_schedule_hold_v1(p_gap, gap.provider_id, work.reporting_year, reason); end if;
    -- CF-247 s2026: the scope is bound to this work at its first step; a replaced or changed scope holds it (never carried over)
    v_scope_now := security.authorised_key_scope_check_v1(gap.provider_id, 'fees', 'fee_schedule:' || reg.schedule_key, artifact.id, artifact.content_hash);
    if work.authorised_scope is null then
      update pipeline.brain_fee_schedule_work set authorised_scope = jsonb_build_object('id', v_scope_now->'id', 'digest', v_scope_now->>'digest') where gap_id = p_gap;
    elsif work.authorised_scope->>'id' is distinct from v_scope_now->>'id' or work.authorised_scope->>'digest' is distinct from v_scope_now->>'digest' then
      return security.brain_fee_schedule_hold_v1(p_gap, gap.provider_id, work.reporting_year, 'AUTHORISED_SCOPE_CHANGED_SINCE_PREVIEW');
    end if;
  end if;
  if artifact.id is null then
    return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'RETAINED_FEE_SCHEDULE_MISSING');
  end if;
  if p_action='schedule_preview' then
    if work.preview is null or work.year_context is null or coalesce((work.preview->>'bound')::int,0)=0 then
      return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'FEE_SCHEDULE_PREVIEW_UNPROVED');
    end if;
    return jsonb_build_object('status','advance','schedule',reg.schedule_key,'sha256',artifact.content_hash,'preview',work.preview);
  end if;
  if p_action='registration_row' and exists(
    select from pipeline.sources s join pipeline.course_fact_source_qualifications q on q.source_id=s.id
    where s.provider_id=gap.provider_id and s.url=reg.url and s.source_type='provider_fee_schedule' and s.status='active'
      and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains)
      and q.metadata->>'sha256'=artifact.content_hash and q.metadata->>'evidence_id'=artifact.id::text
      and q.metadata->>'schedule_key'=reg.schedule_key
  ) then
    return jsonb_build_object('status','advance','schedule',reg.schedule_key,'sha256',artifact.content_hash,'source_already_qualified',true);
  end if;
  if p_action='schedule_apply' and work.admission is not null then
    total:=jsonb_array_length(coalesce(work.admission->'receipts','[]'));
    if total=0 then
      return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,
        coalesce(work.admission->>'reason','FEE_SCHEDULE_WRITER_ADMITTED_NO_ROWS'));
    end if;
    if security.pilot_write_validator_md5_v1() is distinct from (select q.validator_md5
      from pipeline.pilot_write_validator_qualifications q where q.verdict='pass' order by q.id desc limit 1) then
      return jsonb_build_object('status','wait','reason','VALIDATOR_QUALIFICATION_REQUIRED','receipts',total);
    end if;
    for receipt in select x.id::bigint from jsonb_array_elements_text(work.admission->'receipts') x(id)
      left join lateral(select v.state,v.validated_at from pipeline.pilot_write_outcomes v
        where v.receipt_event_id=x.id::bigint order by v.id desc limit 1) o on true
      where o.state is null or o.state='cannot_validate'
      order by o.validated_at nulls first,x.id::bigint
      limit security.pipeline_num_v1('d74.field_readbacks_per_batch',20)::integer
    loop
      perform security.pilot_write_validate_v1(receipt,0,true);
    end loop;
    select count(*) filter(where o.state='valid'),count(*) filter(where o.state='invalid'),
      count(*) filter(where o.state is null or o.state='cannot_validate') into checked,invalid,unresolved
    from jsonb_array_elements_text(work.admission->'receipts') x(id)
    left join lateral(select v.state from pipeline.pilot_write_outcomes v
      where v.receipt_event_id=x.id::bigint order by v.id desc limit 1) o on true;
    if security.d74_batch_must_stop_v1(total,invalid) then
      return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'FEE_SCHEDULE_D57_STOP');
    end if;
    if unresolved=0 then
      if invalid>0 then
        return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'FEE_SCHEDULE_ROWS_INVALID');
      end if;
      perform security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'NO_MATCHED_CURRENT_SCHEDULE_ROW');
    end if;
    return jsonb_build_object('status',case when unresolved>0 then 'wait' else 'solved' end,
      'receipts',total,'valid',checked,'invalid',invalid,'unresolved',unresolved,'schedule',reg.schedule_key);
  end if;
  if p_action in ('registration_row','schedule_apply') and (work.preview is null or work.year_context is null) then
    return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'EXACT_SCHEDULE_PREVIEW_MISSING');
  end if;
  mode:=case p_action when 'year_context_read' then 'dry_run' when 'registration_row' then 'register_source' else 'apply' end;
  -- CF-247 s2004: an answered request older than a relevant cause change is asked again once from the same pinned copy (never an apply; never while pending)
  if work.request_action is distinct from p_action
     or (p_action <> 'schedule_apply' and work.request_id is not null
         and exists (select from net._http_response n0 where n0.id = work.request_id)
         and work.updated_at < coalesce(security.gap_cause_changed_at_v1(gap.provider_id, coalesce(gap.module, 'fees')), '-infinity'::timestamptz)) then
    requested:=pipeline.svc_pilot_submit_nonce('fee-schedule-etl',jsonb_build_object('mode',mode,
      'schedule',reg.schedule_key,'provider_id',gap.provider_id,'retained_only',true,
      'storage_path',artifact.storage_path,'expected_sha256',artifact.content_hash));
    update pipeline.brain_fee_schedule_work set schedule_key=reg.schedule_key,evidence_id=artifact.id,sha256=artifact.content_hash,
      request_action=p_action,request_id=requested,lost_retry_of=null,updated_at=now() where gap_id=p_gap;  -- s1995: a new action has its own one re-request
    return jsonb_build_object('status','wait','reason','RETAINED_SCHEDULE_REQUESTED','request_id',requested);
  end if;
  select * into response from net._http_response n where n.id=work.request_id;
  if response.id is null then
    -- s1995 Engine-FeeScheduleLostResponseRetry: a reply that is still queued, or younger than the setting, is pending
    if exists(select from net.http_request_queue q where q.id=work.request_id)
       or exists(select from pipeline.edge_invocations i where i.request_id=work.request_id and i.lease_until>now())
       or work.updated_at > now()-make_interval(mins => greatest(5,security.pipeline_num_v1('fee_schedule.lost_reply_after_minutes',30)::integer)) then
      return jsonb_build_object('status','wait','reason','RETAINED_SCHEDULE_WORKER_PENDING');
    end if;
    if work.lost_retry_of is not null then  -- this action's one re-request is spent
      return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'RETAINED_SCHEDULE_WORKER_LOST');
    end if;
    if p_action='schedule_apply' then  -- s1998: an apply whose reply is lost may have written; never applied twice
      return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'RETAINED_SCHEDULE_APPLY_REPLY_LOST');
    end if;
    if exists(select from pipeline.brain_fee_schedule_work o
        join pipeline.gap_register og on og.id=o.gap_id and og.state='open'
        join pipeline.evidence_artifacts oe on oe.id=o.evidence_id
        join pipeline.evidence_artifacts me on me.id=work.evidence_id
      where o.gap_id<>p_gap and o.provider_id=work.provider_id and o.schedule_key=work.schedule_key
        and o.reporting_year=work.reporting_year and oe.captured_at>me.captured_at) then
      return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'RETAINED_SCHEDULE_SUPERSEDED');
    end if;
    perform set_config('edge.attempt','2',true), set_config('edge.retry_of',work.request_id::text,true);  -- lineage in pipeline.edge_invocations
    requested:=pipeline.svc_pilot_submit_nonce('fee-schedule-etl',jsonb_build_object('mode',mode,
      'schedule',reg.schedule_key,'provider_id',gap.provider_id,'retained_only',true,
      'storage_path',artifact.storage_path,'expected_sha256',artifact.content_hash));
    perform set_config('edge.attempt','',true), set_config('edge.retry_of','',true);
    update pipeline.brain_fee_schedule_work set lost_retry_of=work.request_id,request_id=requested,updated_at=now() where gap_id=p_gap;
    return jsonb_build_object('status','wait','reason','RETAINED_SCHEDULE_REREQUESTED','request_id',requested,'lost_request_id',work.request_id);
  end if;
  if response.timed_out or response.error_msg is not null or not pg_input_is_valid(response.content,'jsonb') then
    return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'RETAINED_SCHEDULE_WORKER_FAILED');
  end if;
  answer:=response.content::jsonb;
  if response.status_code is distinct from 200 or answer->'ok' is distinct from 'true'::jsonb
    or answer->>'mode' is distinct from mode or answer->>'schedule' is distinct from reg.schedule_key
    or answer->>'sha256' is distinct from artifact.content_hash then
    reason:=case when answer->>'reason'='FEE_SCHEDULE_YEAR_OR_AUDIENCE_UNPROVED' then answer->>'reason'
      when p_action='registration_row' then 'FEE_SCHEDULE_SOURCE_NOT_QUALIFIED'
      else 'RETAINED_SCHEDULE_RESPONSE_UNPROVED' end;
    return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,reason);
  end if;
  if p_action='year_context_read' and nullif(btrim(answer->>'year_context'),'') is not null then
    update pipeline.brain_fee_schedule_work set year_context=answer->>'year_context',preview=answer->'preview',updated_at=now()
      where gap_id=p_gap;
    return jsonb_build_object('status','advance','year_context',answer->>'year_context','sha256',artifact.content_hash);
  elsif p_action='registration_row' and answer#>'{registration,registered}'='true'::jsonb then
    update pipeline.brain_fee_schedule_work set registration=answer->'registration',updated_at=now() where gap_id=p_gap;
    return jsonb_build_object('status','advance','qualification',answer->'registration','sha256',artifact.content_hash);
  elsif p_action='schedule_apply' and jsonb_typeof(answer->'applied')='object' then
    update pipeline.brain_fee_schedule_work set admission=answer->'applied',updated_at=now() where gap_id=p_gap;
    return jsonb_build_object('status','wait','reason','FEE_SCHEDULE_D57_READBACK_PENDING','admission',answer->'applied');
  end if;
  return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'RETAINED_SCHEDULE_RESPONSE_INCOMPLETE');
end $function$;

do $rb$
begin
  if security.evidence_object_readback_v1(null) is distinct from 'EVIDENCE_NOT_FOUND' then raise exception 's2169 read-back: evidence_object_readback_v1'; end if;
  if not security.fee_schedule_copy_form_ok_v1('html', 'text/html; charset=utf-8') or security.fee_schedule_copy_form_ok_v1(null, 'text/markdown')
     or not security.fee_schedule_copy_form_ok_v1(null, 'application/pdf') then raise exception 's2169 read-back: fee_schedule_copy_form_ok_v1'; end if;
  if pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) not like '%evidence_refresh_v1%'
     or pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) not like '%NO_BLANK_OR_OLDER_VERIFIED_FEE_ROWS%' then
    raise exception 's2169 read-back: svc_fee_schedule_apply_verified_v1'; end if;
  if pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure) not like '%fee_work_repair_v1%' then
    raise exception 's2169 read-back: brain_fee_schedule_step_v1'; end if;
end $rb$;
