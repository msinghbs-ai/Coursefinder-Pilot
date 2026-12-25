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
insert into ref.countries (id, iso_alpha2, iso_alpha3, name, default_currency_code) values (fx.id('abroad'), 'NZ', 'NZL', 'Fixture second country', 'NZD');
select fx.fee_provider('p1'), fx.fee_provider('p2');
update ref.countries set default_currency_code = 'AUD' where id = fx.id('country');
update catalogue.providers set country_id = fx.id('abroad') where id = fx.id('p2');
insert into search.enrichment_source_gates (projection_code, domain_code, source_id, gate_status, approval_ref) select 'courses', 'course_intake', fx.id('src-' || p), 'approved', 'fixture' from unnest(array['p1', 'p2']) p;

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
select fx.abroad('a1', '104040'), fx.prints('p2', 'j2', 'a1', 'a1-a', 'NZ$');
-- GAP on main, no change proposed: a design decision for the Platform Admin. security.d74_course_pages_v1 reads pages of universities in Australia only and
-- matches a printed code to the CRICOS register only; security.d74_fee_batch_v1 writes AUD only.
select fx.is('T20.2 GAP: D74 does not read the second country at all', fx.d74('p2', 'j2'), '0 0');
select fx.is('T20.2 GAP: and leaves no reason for its pages', (select count(*)::text from pipeline.d74_row_dispositions where evidence_id = fx.id('a1-a')), '0');
select fx.is('T20.3 Admit now goes through the same path as at home', fx.now('j2'), '{"admitted": 1} {"admitted": 1}');
\if :own
  select fx.is('T20.3 the fee is kept in the country''s own currency, with the start', fx.live('a1'), '0 NZD 41000 annual international + 03-01');
  select fx.is('T20.3 and told so by both consumers', fx.website('a1') || ' / ' || fx.zoho('a1'), '0 NZD 41000 annual / 0 NZD 41000 annual');
\else
  -- GAP on main, reported to S1-Build (proposed-sql/t20-fee-currency-of-the-country.sql)
  select fx.is('T20.3 GAP: but keeps the fee as Australian dollars, with the start', fx.live('a1'), '0 AUD 41000 annual international + 03-01');
  select fx.is('T20.3 GAP: and both consumers tell it so', fx.website('a1') || ' / ' || fx.zoho('a1'), '0 AUD 41000 annual / 0 AUD 41000 annual');
\endif
select fx.prints('p1', 'j3', 'h1', 'h1-b', 'A$');
select fx.is('T20.3 at home Admit now changes nothing', fx.now('j3'), '{"unchanged": 1} {"unchanged": 1}');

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
select fx.is('T20.4 a page read with the new version is not used before the switch', security.reader_job_admit_intakes_v1(fx.id('j4'))->>'counts', '{"held:module_not_active": 1}');
select fx.is('T20.4 the new version is switched on', security.mapping_module_activate_service_v1(fx.id('p2'), 'intakes', 2, 'fixture')->>'activated', 'true');
select fx.is('T20.4 for that field only, with another digest', fx.pointers() || ' ' || (select d is distinct from fx.digest() from fx.first), 'fees 1, intakes 2 true');
select fx.is('T20.4 now the page is used', security.reader_job_admit_intakes_v1(fx.id('j4'))->>'counts', '{"admitted": 1}');
select set_config('fx.user', fx.id('admin')::text, false);
select fx.is('T20.5 the roll-back returns to the version before', security.mapping_module_rollback_v2(fx.id('p2'), 'intakes', 2, 'fixture')->>'to_version', '1');
select fx.is('T20.5 with exactly the earlier digest', (select (d = fx.digest())::text from fx.first), 'true');
select fx.is('T20.5 what was written stays', fx.live('a2'), 'no-fee + 03-01');
select fx.is('T20.5 the university at home is untouched', (select string_agg(module || ' ' || active_version, ', ' order by module) from pipeline.mapping_module_state where provider_id = fx.id('p1')), 'fees 1, intakes 1');
