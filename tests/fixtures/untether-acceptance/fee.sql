-- The two fee writers (security.d74_fee_batch_v1 and Admit now, security.reader_job_admit_fees_v1) with what the Website and Zoho then answer.
-- Real: both writers, their proofs, the shared native writer, the live write guards below, the search document build and both consumer functions.
-- Stand-ins, each named here and nowhere else:
--   proof selection: the page proofs directly, as the live function does when no container or stored proof exists
--   the hash function of the extensions schema, by the server's own sha256
--   the caller: the service itself, no signed-in person
--   the check between several links of one course: not used, every course has one link; it fails if called
--   the provider's rankings in the consumer answer: none
create function security.d74_fee_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text)
language sql as $$ select * from security.d74_fee_proofs_v2(p_provider, p_job, p_year) $$;
create function security.d74_proof_ready_v1(uuid, uuid, text, integer) returns boolean language sql as 'select true';
create function security.course_page_check_v1(uuid, text) returns jsonb language plpgsql as $$ begin raise exception 'fixture: the page check is not part of this case'; end $$;
create schema auth;
create function auth.uid() returns uuid language sql as 'select null::uuid';
create function auth.role() returns text language sql as $$ select 'service_role' $$;
create function api.website_v2_ranking_summary(uuid) returns jsonb language sql as 'select null::jsonb';
create function extensions.digest(text, text) returns bytea language sql immutable as $$ select sha256(convert_to($1, 'UTF8')) $$;

create trigger course_fee_identity_gate before insert or update on catalogue.course_fees for each row execute function security.course_fee_identity_gate_tg();
create trigger course_fee_year_gate before insert or update on catalogue.course_fees for each row execute function security.gate_fee_year_tg();
create trigger manual_lock_guard before insert or delete or update on catalogue.course_fees for each row execute function security.manual_fact_guard();
create trigger mdg_write_fence before insert or delete or update on catalogue.course_fees for each row execute function security.mdg_write_fence_trg_v1();
create trigger course_fee_one_current after insert or update of status on catalogue.course_fees for each row
  when (new.status = 'active' and new.fee_type = 'provider_current_tuition') execute function security.course_fee_one_current_trg();
create trigger course_fee_previous_year_supersede after insert or update of status, fee_year on catalogue.course_fees for each row
  when (new.status = 'active' and new.fee_year is not null) execute function security.course_previous_year_supersede_tg_v1();
create constraint trigger course_fee_supersede_successor after update of status on catalogue.course_fees deferrable initially deferred for each row
  when (old.status = 'active' and new.status = 'superseded') execute function security.course_fee_supersede_guard_tg();
create trigger d74_row_judgement_tg after insert on pipeline.d74_row_dispositions for each row execute function security.d74_row_judgement_tg_v1();

-- the cases use a year two ahead of the clock, so the year gate is set to allow it; the level band is wide around invented amounts
insert into pipeline.platform_toolset_settings (toolset_key, key, label, kind, value) values
  ('pipeline', 'gates.fee_year_ahead', 'fixture', 'number', '2'), ('pipeline', 'd74.intake_reporting_year_ahead', 'fixture', 'number', '2'),
  ('pipeline', 'd74.fee_level.fixture_level.min', 'fixture', 'number', '10000'), ('pipeline', 'd74.fee_level.fixture_level.max', 'fixture', 'number', '90000');
insert into ref.countries (id, iso_alpha2, iso_alpha3, name) values (fx.id('home'), 'IN', 'IND', 'Fixture home country');  -- the read-back asks for a student from here
insert into search.enrichment_gates (projection_code, domain_code, gate_status, approval_ref) values ('courses', 'provider_current_tuition', 'approved', 'fixture');
-- the reader rules as main holds them for every university
select fx.rule(null, 'fees', 'allowed_periods', '["year","annual","semester","session","trimester"]'), fx.rule(null, 'fees', 'amount_forms', '["{trim}","{trim}.00"]'),
  fx.rule(null, 'fees', 'aud_markers', '["\\mAUD\\M[[:space:]]*[$]?[[:space:]]*","\\mA[$][[:space:]]*","(?<![[:alpha:]])[$][[:space:]]*"]'),
  fx.rule(null, 'fees', 'basis_patterns', '["annual","per[[:space:]]+year"]'), fx.rule(null, 'fees', 'first_year_patterns', '["first[- ]year (tuition )?fees?"]'),
  fx.rule(null, 'fees', 'foreign_currency_codes', '["USD","NZD"]'), fx.rule(null, 'fees', 'on_filled', '"supersede_if_differs"'),
  fx.rule(null, 'fees', 'period_patterns', '["semester=per[[:space:]]+semester"]'), fx.rule(null, 'fees', 'year_sources', '["quote"]'), fx.rule(null, 'fees', 'year_disclaimer_patterns', '[]');

-- a university whose course page source is approved, and a course that both consumers can serve
create function fx.fee_provider(p text) returns void language plpgsql as $$
begin
  perform fx.provider(p);
  insert into pipeline.sources (id, source_type, system_id, provider_id, url, label) values (fx.id('src-' || p), 'provider_course_page_sweep', fx.id('system'), fx.id(p), 'https://' || p || '.example.test', 'fixture');
  insert into search.enrichment_source_gates (projection_code, domain_code, source_id, gate_status, approval_ref) values ('courses', 'provider_current_tuition', fx.id('src-' || p), 'approved', 'fixture');
end $$;
create function fx.fee_course(p text, k text) returns void language plpgsql as $$
begin
  perform fx.course(p, k, 'Fixture award ' || k);
  update catalogue.courses set course_code = fx.reg(k), duration_value = 3, duration_unit = 'years' where id = fx.id(k);
  insert into search.course_documents (course_id, course_stable_key, provider_id, provider_stable_key, provider_name, course_title, course_code, country_code,
    country_id, search_text, search_tsv, publication_status)
  values (fx.id(k), 'fx-' || k, fx.id(p), 'fx-' || p, 'Fixture provider ' || p, 'Fixture award ' || k, fx.reg(k), 'AU', fx.id('country'), 'fixture', '', 'published');
end $$;
-- the page copy c of course k: it prints q, and the reader read the amount, period and year given
-- s2224 T20.3 (release 385 §2): a reading prints the course's register code under its own scheme's key ("<scheme>"), as both D74 and Admit now
-- read it; for an Australian course that is cricos, the same reading as before
create function fx.reg_key(k text) returns text language sql stable as $$
  select coalesce((select lower(scheme) from catalogue.course_registrations where course_id = fx.id(k) limit 1), 'cricos') $$;
create function fx.fee_page(p text, j text, k text, c text, q text, amount text, period text default 'year', yr int default fx.yr(), body text default null, intl boolean default true) returns void language plpgsql as $$
begin
  perform fx.page(c, fx.id(k), 'https://' || p || '.example.test/courses/' || k, coalesce(body, q), j, jsonb_build_object(fx.reg_key(k), fx.reg(k), fx.reg_key(k) || '_codes', jsonb_build_array(fx.reg(k)),
    'international_view', intl, 'fee_period', period, 'fee', jsonb_build_object('amount', amount, 'period', period, 'year', yr::text, 'quote', q)));
  insert into pipeline.coverage_course_pages (course_id, provider_id, url, status, evidence_id) values (fx.id(k), fx.id(p), 'https://' || p || '.example.test/courses/' || k, 'bound', fx.id(c))
    on conflict (course_id) do update set evidence_id = excluded.evidence_id;
end $$;
create function fx.fee_write(p text, j text) returns jsonb language sql as $$ select security.d74_fee_batch_v1(fx.id(p), fx.id(j), fx.yr(), 40) $$;
create function fx.fee_admit(j text) returns jsonb language sql as $$ select security.reader_job_admit_fees_v1(fx.id(j)) $$;
create function fx.fee_kept(k text) returns text language sql stable as $$
  select coalesce(string_agg(concat_ws(' ', f.fee_year - fx.yr(), trim(f.currency_code), f.amount::float8, f.basis, f.audience), ', ' order by f.amount), 'no-fee')
    from catalogue.course_fees f where f.course_id = fx.id(k) and f.status = 'active' $$;
create function fx.fee_last(k text) returns text language sql stable as $$
  select d.reason from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id where d.course_id = fx.id(k) order by b.created_at desc limit 1 $$;
-- what one consumer answers for the course: year (from the case year), currency, amount, basis
create function fx.price(v jsonb) returns text language sql stable as $$
  select case when v ? 'error' then 'error' when jsonb_typeof(v #> '{item,tuition}') is distinct from 'object' then 'no-fee'
    else concat_ws(' ', (v #>> '{item,tuition,year}')::int - fx.yr(), v #>> '{item,tuition,currency}', (v #>> '{item,tuition,amount}')::float8, v #>> '{item,tuition,basis}') end $$;
create function fx.website(k text) returns text language sql as $$ select fx.price(public.website_v3_course(fx.reg(k), 'AU')) $$;
create function fx.zoho(k text) returns text language sql as $$ select fx.price(public.zoho_v3_course(fx.reg(k))) $$;
