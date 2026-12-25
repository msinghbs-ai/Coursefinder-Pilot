-- T20 (a second country, and a settings version rolled back): the same page shape at a university in Australia and at one in another country, with its own
-- register, currency and home settings. On top of fee.sql. Stand-ins: as in t09.sql and pointer.sql.
create function security.d74_intake_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
language sql as $$ select * from security.d74_intake_proofs_v1(p_provider, p_job, p_year) $$;
create function security.intake_readback_v1(uuid) returns jsonb language sql as $$ select '{"class": "fixture"}'::jsonb $$;
create function security.mapping_case_switch_v1(uuid, text, integer, text, timestamptz) returns jsonb language sql as $$ select '{"applies": false}'::jsonb $$;
create trigger manual_lock_guard before insert or delete or update on catalogue.course_intakes for each row execute function security.manual_fact_guard();
create trigger mdg_write_fence before insert or delete or update on catalogue.course_intakes for each row execute function security.mdg_write_fence_trg_v1();
insert into search.enrichment_gates (projection_code, domain_code, gate_status, approval_ref) values ('courses', 'course_intake', 'approved', 'fixture');
insert into ref.countries (id, iso_alpha2, iso_alpha3, name) values (fx.id('abroad'), 'NZ', 'NZL', 'Fixture second country'), (fx.id('unset'), 'CA', 'CAN', 'Fixture third country, not configured');
insert into pipeline.coverage_admission_countries (country_id, currency_code, identities, approved_ref)
values (fx.id('abroad'), 'NZD', '{"tuition": ["nzqa_code", "exact_title", "manual"], "intakes": ["adapter_code", "nzqa_code", "exact_title", "manual"]}', 'fixture');
insert into pipeline.reader_rules_country (country_code, field, rule_key, value, reason) values ('NZ', 'fees', 'aud_markers', '["\\mNZ[$][[:space:]]*"]', 'fixture'), ('NZ', 'fees', 'foreign_currency_codes', '["USD","AUD"]', 'fixture');
select fx.fee_provider('p1'), fx.fee_provider('p2'), fx.fee_provider('p3');
update catalogue.providers set country_id = fx.id('abroad') where id = fx.id('p2');
update catalogue.providers set country_id = fx.id('unset') where id = fx.id('p3');
insert into search.enrichment_source_gates (projection_code, domain_code, source_id, gate_status, approval_ref) select 'courses', 'course_intake', fx.id('src-' || p), 'approved', 'fixture' from unnest(array['p1', 'p2', 'p3']) p;

-- a course of the second country: its own register, a code of digits only, its own country in the consumer document
create function fx.abroad(k text, code text) returns void language plpgsql as $$
begin
  perform fx.fee_course('p2', k);
  update catalogue.course_registrations set scheme = 'nzqa', registration_code = code where course_id = fx.id(k);
  update catalogue.courses set course_code = code where id = fx.id(k);
  update search.course_documents set country_code = 'NZ', country_id = fx.id('abroad'), course_code = code where course_id = fx.id(k);
end $$;
-- a page printing a yearly fee in its own currency sign and one start; read by job j
create function fx.prints(p text, j text, k text, c text, sign text) returns void language plpgsql as $$
declare q text := 'International tuition ' || fx.yr() || ': ' || sign || '41,000 per year'; s text := 'Starts ' || fx.say(fx.d(3, 1));
begin
  perform fx.job(p, j), fx.fee_page(p, j, k, c, q, '41000', 'year', fx.yr(), q || ' ' || s);
  update pipeline.reader_job_results set output = jsonb_set(output, '{fee}', output->'fee' || jsonb_build_object('amount', 41000, 'year', fx.yr())) || jsonb_build_object('fee_status', 'read', 'intake_status', 'read',
    'intakes', jsonb_build_array(jsonb_build_object('kind', 'dated', 'period', 'Start', 'date', fx.d(3, 1), 'year', fx.yr(), 'campus', '', 'quote', s))) where evidence_id = fx.id(c) and route = 'fields_v1';
end $$;
create function fx.d74(p text, j text) returns text language sql as $$
  select concat_ws(' ', security.d74_fee_batch_v1(fx.id(p), fx.id(j), fx.yr(), 40)->>'written', security.d74_intake_batch_v1(fx.id(p), fx.id(j), fx.yr(), 40)->>'written') $$;
create function fx.now(j text) returns text language sql as $$ select concat_ws(' ', security.reader_job_admit_fees_v1(fx.id(j))->>'counts', security.reader_job_admit_intakes_v1(fx.id(j))->>'counts') $$;
create function fx.live(k text) returns text language sql stable as $$
  select fx.fee_kept(k) || ' + ' || coalesce((select string_agg(to_char(start_date, 'MM-DD'), ',') from catalogue.course_intakes where course_id = fx.id(k) and status = 'active'), 'no-start') $$;

select fx.fee_course('p1', 'h1'), fx.prints('p1', 'j1', 'h1', 'h1-a', 'A$');
select fx.is('T20.1 at home D74 writes the fee and the start', fx.d74('p1', 'j1'), '1 1');
select fx.is('T20.1 as printed', fx.live('h1'), '0 AUD 41000 annual international + 03-01');
select fx.abroad('a1', '104040'), fx.prints('p2', 'j2', 'a1', 'a1-a', 'NZ$'), fx.abroad('a3', '104043'), fx.prints('p2', 'j5', 'a3', 'a3-a', 'NZ$');
create function fx.reasons(c text) returns text language sql stable as $$ select coalesce(string_agg(distinct d.reason, ', '), 'none') from pipeline.d74_row_dispositions d where d.evidence_id = fx.id(c) $$;
\if :own
  select fx.is('T20.2 D74 writes the second country''s fee and start through the same path', fx.d74('p2', 'j2'), '1 1');
  select fx.is('T20.2 in its own currency', fx.live('a1'), '0 NZD 41000 annual international + 03-01');
  select fx.is('T20.3 so does Admit now', fx.now('j5'), '{"admitted": 1} {"admitted": 1}');
  select fx.is('T20.3 the same', fx.live('a3'), fx.live('a1'));
  select fx.is('T20.3 both consumers tell both', fx.website('a1') || ' / ' || fx.zoho('a1') || ' / ' || fx.website('a3') || ' / ' || fx.zoho('a3'), '0 NZD 41000 annual / 0 NZD 41000 annual / 0 NZD 41000 annual / 0 NZD 41000 annual');
\else
  -- GAP on main, reported to S1-Build (proposed-sql/t20-country-from-its-configuration.sql)
  select fx.is('T20.2 GAP: D74 does not read the second country at all', fx.d74('p2', 'j2'), '0 0');
  select fx.is('T20.2 GAP: and leaves no reason for its pages', fx.reasons('a1-a'), 'none');
  select fx.is('T20.3 Admit now goes through the same path as at home', fx.now('j5'), '{"admitted": 1} {"admitted": 1}');
  select fx.is('T20.3 GAP: but keeps the fee as Australian dollars, with the start', fx.live('a3'), '0 AUD 41000 annual international + 03-01');
  select fx.is('T20.3 GAP: and both consumers tell it so', fx.website('a3') || ' / ' || fx.zoho('a3'), '0 AUD 41000 annual / 0 AUD 41000 annual');
\endif
select fx.prints('p1', 'j3', 'h1', 'h1-b', 'A$');
select fx.is('T20.3 at home Admit now changes nothing', fx.now('j3'), '{"unchanged": 1} {"unchanged": 1}');

-- a third country has no active configuration row
select fx.fee_course('p3', 'u1'), fx.prints('p3', 'j6', 'u1', 'u1-a', 'C$');
\if :own
  select fx.is('T20.4 with no configuration D74 writes nothing', fx.d74('p3', 'j6'), '0 0');
  select fx.is('T20.4 and says why', fx.reasons('u1-a'), 'COUNTRY_NOT_CONFIGURED');
  select fx.is('T20.4 Admit now holds the fee with the same reason', security.reader_job_admit_fees_v1(fx.id('j6'))->>'counts', '{"held:COUNTRY_NOT_CONFIGURED": 1}');
  select fx.is('T20.4 no fee is kept', fx.fee_kept('u1'), 'no-fee');
\else
  -- GAP on main
  select fx.is('T20.4 GAP: with no configuration Admit now keeps the fee as Australian dollars', security.reader_job_admit_fees_v1(fx.id('j6'))->>'counts', '{"admitted": 1}');
  select fx.is('T20.4 GAP: a currency nobody printed', fx.fee_kept('u1'), '0 AUD 41000 annual international');
\endif

-- a new settings version for the second country's start dates is switched on, used, and rolled back
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('fx.user', true), '')::uuid $$;
insert into security.roles (code, name, rank, status) values ('fixture_admin', 'Fixture admin', 6, 'active');
insert into security.user_roles (user_id, role_code) values (fx.id('admin'), 'fixture_admin');
insert into pipeline.platform_toolset_settings (toolset_key, key, label, kind, value) values ('pipeline', 'cycle.intended_reader_build', 'fixture', 'text', '"aaaaaaaaaaaa"');
insert into pipeline.reader_build_confirmations (build, reason, confirmed_by, confirmed_at) values ('aaaaaaaaaaaa', 'fixture', 'fixture', now() - interval '1 hour');
insert into pipeline.uni_adapters (provider_id, reason) values (fx.id('p2'), 'fixture');
insert into pipeline.uni_adapter_mapping_versions (provider_id, version, mapping, state, reason, qualified_at, qualification)
values (fx.id('p2'), 2, '{"intakes": {"layout": "two"}}', 'qualified', 'fixture', now(), jsonb_build_object('reader_build', 'aaaaaaaaaaaa', 'bound_at', now(),
  'against_admitted', '{"baseline": "admitted", "intake_agree": 10, "intake_compared": 10, "intake_pilot_only": 0}'::jsonb));
create function fx.pointers() returns text language sql stable as $$ select string_agg(module || ' ' || active_version, ', ' order by module) from pipeline.mapping_module_state where provider_id = fx.id('p2') $$;
create function fx.digest() returns text language sql stable as $$
  select security.mapping_module_digest_v1(fx.id('p2'), active_version, 'intakes') from pipeline.mapping_module_state where provider_id = fx.id('p2') and module = 'intakes' $$;
create table fx.first as select fx.digest() d;
select fx.abroad('a2', '104041'), fx.prints('p2', 'j4', 'a2', 'a2-a', 'NZ$');
update pipeline.reader_job_manifests set mappings = jsonb_build_array(jsonb_build_object('provider_id', fx.id('p2'), 'mapping_version', 2)) where job_id = fx.id('j4');
select fx.is('T20.5 a page read with the new version is not used before the switch', security.reader_job_admit_intakes_v1(fx.id('j4'))->>'counts', '{"held:module_not_active": 1}');
select fx.is('T20.5 the new version is switched on', security.mapping_module_activate_service_v1(fx.id('p2'), 'intakes', 2, 'fixture')->>'activated', 'true');
select fx.is('T20.5 for that field only, with another digest', fx.pointers() || ' ' || (select d is distinct from fx.digest() from fx.first), 'fees 1, intakes 2 true');
select fx.is('T20.5 now the page is used', security.reader_job_admit_intakes_v1(fx.id('j4'))->>'counts', '{"admitted": 1}');
select set_config('fx.user', fx.id('admin')::text, false);
select fx.is('T20.6 the roll-back returns to the version before', security.mapping_module_rollback_v2(fx.id('p2'), 'intakes', 2, 'fixture')->>'to_version', '1');
select fx.is('T20.6 with exactly the earlier digest', (select (d = fx.digest())::text from fx.first), 'true');
select fx.is('T20.6 what was written stays', fx.live('a2'), 'no-fee + 03-01');
select fx.is('T20.6 the university at home is untouched', (select string_agg(module || ' ' || active_version, ', ' order by module) from pipeline.mapping_module_state where provider_id = fx.id('p1')), 'fees 1, intakes 1');
