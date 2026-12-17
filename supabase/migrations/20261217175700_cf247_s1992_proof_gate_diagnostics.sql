-- CF-247 s1992 Engine-ProofGateDiagnostics (Platform Admin, approved by name; SS-Programme-Control #3454, 17 Dec 2026 18:55 AEDT; trace #3453; controls #3455;
--   Platform Admin P0 19:14 item 3).
-- The fault: security.field_check_d74_tg_v1 recorded a D74 refusal OFFICIAL_COURSE_BINDING_MISSING as outcome no_page with no held reason, so a stored
--   copy refused at the binding comparison was reported as a missing page (281 ledger rows: 133 intakes, 133 English, 12 fees, 3 deadlines).
-- Change (diagnostics only; no admission, eligibility, capture, schedule, permission or setting changes):
--   1. security.d74_binding_diagnostic_v1(provider, course, evidence, field): the exact failed comparison at the binding gate: the active official link and
--      the stored copy's address, their hosts, the same-course-page result and rule, the effective page view of the active mapping, the identity state,
--      the retry trigger (what change can alter the result) and the later gates the attempt did not reach.
--   2. security.field_check_d74_tg_v1 (one guarded edit): a binding refusal with a stored copy is recorded as held with its reason and that diagnostic;
--      no_page is kept only when there is no stored copy. The original D74 decision (reason, job, receipt) is preserved as before.
--   3. The 281 existing rows are re-marked held with their reason and the diagnostic; the earlier outcome is kept in detail.s1992_prior_outcome.
-- No catalogue value; no job; no setting.
-- Replaces: security.field_check_d74_tg_v1() (live md5 f8aa3695ecc8ea4ed9fba5d25f911ee9; one guarded text edit)
-- Retires: nothing
create or replace function security.d74_binding_diagnostic_v1(p_provider uuid, p_course uuid, p_evidence uuid, p_field text)
returns jsonb language sql stable security definer set search_path = '' as $f$
  with e as (select x.id, x.source_url, x.content_hash, (x.storage_path is not null) stored from pipeline.evidence_artifacts x where x.id = p_evidence),
       l as (select k.url from catalogue.course_links k where k.course_id = p_course and k.status = 'active' and k.link_type in ('official_course', 'official')
              order by (k.link_type = 'official_course') desc, k.is_primary desc nulls last, k.updated_at desc nulls last, k.id limit 1),
       m as (select mv.version, mv.mapping#>>'{page_view,type}' view_type from pipeline.mapping_module_state s
               join pipeline.uni_adapter_mapping_versions mv on (mv.provider_id, mv.version) = (s.provider_id, s.active_version)
              where s.provider_id = p_provider order by (s.module = p_field) desc, s.active_version desc limit 1)
  select jsonb_build_object(
    'stage', 'official_course_binding',
    'rule', 'security.d74_same_course_page_v1',
    'stored_copy', (select e.stored from e),
    'evidence_sha256', (select e.content_hash from e),
    'source_url', (select e.source_url from e),
    'source_host', (select lower(substring(e.source_url from '^[a-zA-Z]+://([^/?#]+)')) from e),
    'link_url', (select l.url from l),
    'link_host', (select lower(substring(l.url from '^[a-zA-Z]+://([^/?#]+)')) from l),
    'cause', case when p_course is null then 'identity_unresolved'
                  when not exists (select from l) then 'official_link_absent'
                  when (select lower(substring(l.url from '^[a-zA-Z]+://([^/?#]+)')) from l) is distinct from
                       (select lower(substring(e.source_url from '^[a-zA-Z]+://([^/?#]+)')) from e) then 'different_host'
                  when not security.d74_same_course_page_v1(p_provider, (select l.url from l), (select e.source_url from e)) then 'not_the_same_course_page'
                  else 'binding_refused' end,
    'same_course_page', case when exists (select from l) and exists (select from e)
                             then security.d74_same_course_page_v1(p_provider, (select l.url from l), (select e.source_url from e)) end,
    'mapping_version', (select m.version from m), 'page_view_type', (select m.view_type from m),
    'retry_trigger', jsonb_build_array('official_course_link_changed', 'companion_evidence_recognised', 'mapping_page_view_changed', 'stored_copy_changed'),
    'gates_not_reached', jsonb_build_array('international_view', 'target_year', 'quote_on_page', 'campus', 'period_or_calendar', 'on_filled', 'validator', 'writer'),
    'change_ref', 'CF-247 s1992')
$f$;
revoke all on function security.d74_binding_diagnostic_v1(uuid, uuid, uuid, text) from public, anon, authenticated;
comment on function security.d74_binding_diagnostic_v1(uuid, uuid, uuid, text) is 'CF-247 s1992: the exact failed comparison of a D74 binding refusal (link and stored copy, hosts, rule, view), its retry trigger and the gates not reached.';

do $e$
declare d text := replace(pg_get_functiondef('security.field_check_d74_tg_v1()'::regprocedure), chr(13), '');
        a_old constant text := $o$               'outcome', case n.reason when 'ADMITTED' then 'new' when 'FIELD_ALREADY_FILLED' then 'same'
                                        when 'OFFICIAL_COURSE_BINDING_MISSING' then 'no_page' else 'held' end,
               'held_reason', case when n.reason not in ('ADMITTED', 'FIELD_ALREADY_FILLED', 'OFFICIAL_COURSE_BINDING_MISSING') then n.reason end,$o$;
        a_new constant text := $n$               -- s1992: a binding refusal of a stored copy is held with its reason; no_page only when no copy is stored
               'outcome', case when n.reason = 'ADMITTED' then 'new' when n.reason = 'FIELD_ALREADY_FILLED' then 'same'
                               when n.reason = 'OFFICIAL_COURSE_BINDING_MISSING'
                                    and not exists (select from pipeline.evidence_artifacts e0 where e0.id = n.evidence_id and e0.storage_path is not null) then 'no_page'
                               else 'held' end,
               'held_reason', case when n.reason not in ('ADMITTED', 'FIELD_ALREADY_FILLED')
                                     and (n.reason <> 'OFFICIAL_COURSE_BINDING_MISSING'
                                          or exists (select from pipeline.evidence_artifacts e0 where e0.id = n.evidence_id and e0.storage_path is not null)) then n.reason end,$n$;
        b_old constant text := $o$               'detail', jsonb_build_object('reason', n.reason, 'job_id', b.job_id, 'receipt_id', n.receipt_id)))$o$;
        b_new constant text := $n$               'detail', jsonb_build_object('reason', n.reason, 'job_id', b.job_id, 'receipt_id', n.receipt_id)
                         || case when n.reason = 'OFFICIAL_COURSE_BINDING_MISSING'  -- s1992: the exact failed comparison
                                 then jsonb_build_object('diagnostic', security.d74_binding_diagnostic_v1(b.provider_id, n.course_id, n.evidence_id, b.field))
                                 else '{}'::jsonb end))$n$;
begin
  if md5(pg_get_functiondef('security.field_check_d74_tg_v1()'::regprocedure)) <> 'f8aa3695ecc8ea4ed9fba5d25f911ee9' then
    raise exception 's1992: security.field_check_d74_tg_v1 is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 or (length(d) - length(replace(d, b_old, ''))) / length(b_old) <> 1 then
    raise exception 's1992: anchor not found once';
  end if;
  execute replace(replace(d, a_old, a_new), b_old, b_new);
end $e$;

-- 3. the existing rows: held with their reason and diagnostic; the earlier outcome kept
update pipeline.field_check_ledger g
   set outcome = 'held', held_reasons = array['OFFICIAL_COURSE_BINDING_MISSING'],
       detail = coalesce(g.detail, '{}'::jsonb) || jsonb_build_object('s1992_prior_outcome', g.outcome,
                  'diagnostic', security.d74_binding_diagnostic_v1(g.provider_id, g.course_id, g.evidence_id, g.field))
 where g.outcome = 'no_page' and g.detail->>'reason' = 'OFFICIAL_COURSE_BINDING_MISSING'
   and exists (select from pipeline.evidence_artifacts e where e.id = g.evidence_id and e.storage_path is not null);

do $rb$
begin
  if pg_get_functiondef('security.field_check_d74_tg_v1()'::regprocedure) !~ 'security\.d74_binding_diagnostic_v1\(b\.provider_id, n\.course_id, n\.evidence_id, b\.field\)' then
    raise exception 's1992 read-back: trigger';
  end if;
  if exists (select from pipeline.field_check_ledger g where g.outcome = 'no_page' and g.detail->>'reason' = 'OFFICIAL_COURSE_BINDING_MISSING'
              and exists (select from pipeline.evidence_artifacts e where e.id = g.evidence_id and e.storage_path is not null)) then
    raise exception 's1992 read-back: a stored copy is still recorded as no page';
  end if;
end $rb$;
