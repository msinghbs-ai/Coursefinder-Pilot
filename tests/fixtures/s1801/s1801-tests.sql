-- CF-247 s1801 executed cases. Runs only inside a rolled-back rehearsal after 20261213241000, with s1801-before.sql run before the migration.
create temp table s1801_after (field text, provider_id uuid, job_id uuid, evidence_id uuid, row_number bigint, reason text);
insert into s1801_after select c.field, c.provider_id, c.job_id, p.evidence_id, p.row_number, p.reason from s1801_cases c
   cross join lateral security.d74_fee_proofs_v1(c.provider_id, c.job_id, c.reporting_year) p where c.field = 'fees';
insert into s1801_after select c.field, c.provider_id, c.job_id, p.evidence_id, p.row_number, p.reason from s1801_cases c
   cross join lateral security.d74_english_proofs_v1(c.provider_id, c.job_id, c.reporting_year) p where c.field = 'english';
insert into s1801_after select c.field, c.provider_id, c.job_id, p.evidence_id, p.row_number, p.reason from s1801_cases c
   cross join lateral security.d74_intake_proofs_v1(c.provider_id, c.job_id, c.reporting_year) p where c.field = 'intakes' and c.n <= 5;
insert into s1801_after select c.field, c.provider_id, c.job_id, p.evidence_id, p.row_number, p.reason from s1801_cases c
   cross join lateral security.d74_intake_proofs_v1(c.provider_id, c.job_id, c.reporting_year) p where c.field = 'intakes' and c.n > 5;
create temp table s1801_t (n int, name text, pass boolean, detail jsonb);
insert into s1801_t select 1, 'identical dispositions before and after for the 10 most recent batches of each field',
  not exists ((select * from s1801_before except all select * from s1801_after) union all (select * from s1801_after except all select * from s1801_before)),
  (select jsonb_build_object('cases', (select jsonb_object_agg(field, n) from (select field, count(*) n from s1801_cases group by 1) a),
     'rows', (select jsonb_object_agg(field || ':' || reason, n) from (select field, reason, count(*) n from s1801_before group by 1, 2) b),
     'differ', (select count(*) from ((select * from s1801_before except all select * from s1801_after) union all (select * from s1801_after except all select * from s1801_before)) d)));
do $t$
declare v jsonb; ok boolean; p uuid := (select provider_id from s1801_cases where field = 'fees' limit 1); e text;
begin
  insert into s1801_t values (2, 'every key has an active global value equal to its seed; R10 and R12 at today''s value',
    (select count(*) from pipeline.reader_rule_keys) = 25 and not exists (select 1 from pipeline.reader_rule_keys k where not exists
      (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = k.field and r.rule_key = k.rule_key and r.state = 'active'))
    and security.reader_rule_v1(null, 'fees', 'on_filled', null) = '"hold"' and security.reader_rule_v1(null, 'aer', 'layer4_decider', null) = '"native_rules"',
    jsonb_build_object('keys', (select count(*) from pipeline.reader_rule_keys), 'shown', (select count(*) from pipeline.platform_toolset_settings where toolset_key = 'reader_rules')));
  begin perform security.reader_rule_set_v1('global', null, 'fees', 'on_filled', '"supersede_if_differs"', 'rehearsal: refused'); ok := false;
  exception when others then ok := sqlerrm like '%accepts only%'; e := sqlerrm; end;
  insert into s1801_t values (3, 'R10 accepts only hold', ok, jsonb_build_object('error', e));
  begin perform security.reader_rule_set_v1('global', null, 'fees', 'basis_patterns', '["annual", "per(year"]', 'rehearsal: refused'); ok := false;
  exception when others then ok := sqlerrm like '%not a valid regular expression%'; e := sqlerrm; end;
  insert into s1801_t values (4, 'a regular expression that does not compile is refused', ok, jsonb_build_object('error', e));
  v := security.reader_rule_set_v1('provider', p, 'fees', 'aud_markers', '["\\mAUD\\M[[:space:]]*[$]?[[:space:]]*", "\\mAU?[$][[:space:]]*", "(?<![[:alpha:]])[$][[:space:]]*"]', 'rehearsal: AU$ for one provider');
  insert into s1801_t values (5, 'a provider value comes before the global value and is logged with its reverse',
    security.reader_rule_v1(p, 'fees', 'aud_markers', null) -> 1 = '"\\mAU?[$][[:space:]]*"' and security.reader_rule_v1(null, 'fees', 'aud_markers', null) -> 1 = '"\\mA[$][[:space:]]*"'
    and exists (select 1 from pipeline.admin_control_events a where a.area = 'reader_rules' and a.detail->>'provider_id' = p::text and a.detail ? 'reverse'), v);
  v := security.reader_rule_set_v1('provider', p, 'fees', 'aud_markers', null, 'rehearsal: back to the global value');
  insert into s1801_t values (6, 'retiring a provider value returns the global value; the retired row is kept',
    security.reader_rule_v1(p, 'fees', 'aud_markers', null) = security.reader_rule_v1(null, 'fees', 'aud_markers', null)
    and exists (select 1 from pipeline.reader_rules r where r.provider_id = p and r.state = 'retired'), v);
  update pipeline.platform_toolset_settings set value = '["year", "annual", "per year"]', reason = 'rehearsal: screen change', updated_at = now()
   where toolset_key = 'reader_rules' and key = 'fees.allowed_periods';
  insert into s1801_t values (7, 'a change on Settings › Toolsets & limits applies to the global rule and is logged',
    security.reader_rule_v1(null, 'fees', 'allowed_periods', null) = '["year", "annual", "per year"]'
    and exists (select 1 from pipeline.admin_control_events a where a.area = 'reader_rules' and a.target = 'global:-:fees.allowed_periods'), '{}'::jsonb);
  begin update pipeline.platform_toolset_settings set value = '"supersede_if_differs"', reason = 'rehearsal: refused' where toolset_key = 'reader_rules' and key = 'intakes.on_filled'; ok := false;
  exception when others then ok := sqlerrm like '%accepts only%'; e := sqlerrm; end;
  insert into s1801_t values (8, 'the screen path refuses a value its key does not accept', ok, jsonb_build_object('error', e));
  insert into s1801_t values (9, 'R6 domestic address read from the rule; R5 url_path as a whole segment',
    security.d74_domestic_course_url_v1('https://x.edu.au/c?studentType=dom#a') and not security.d74_domestic_course_url_v1('https://x.edu.au/c?studentType=int')
    and security.d74_year_source_v1(null, 2027, '["url_path"]', 'no year', 'https://x.edu.au/2027/course', null) = 'url_path'
    and security.d74_year_source_v1(null, 2027, '["url_path"]', 'no year', 'https://x.edu.au/course-2027', null) is null
    and security.d74_year_source_v1(null, 2027, '["quote"]', 'Fees 2027 annual', null, null) = 'quote', '{}'::jsonb);
  insert into s1801_t values (10, 'A3 and Rule B compile with the rule reads',
    pg_get_functiondef('security.layer4_review_decide_impl(uuid,text,text,jsonb)'::regprocedure) like '%layer4_decider%'
    and pg_get_functiondef('security.d74_rule_b_v1(uuid,integer,text,text,text,date)'::regprocedure) like '%calendar_sources%', '{}'::jsonb);
end $t$;
