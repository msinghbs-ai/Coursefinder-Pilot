-- Entry requirements by the student's country: the machine check that admits a university's own country table (security.aer_matrix_machine_admit_v1, with
-- its row rules, completeness gate and apply step), and the answer the Website and Zoho give a student from one country. Runs after fee.sql, whose courses
-- and consumer functions it uses. Real: all of these, and the table's identity, course link and write fence triggers.
-- Not loaded: the route stamp and keep-last-row triggers (no case row has a route, and no case withdraws a country's last row).
-- Stand-in: the platform's own system user.
create function security.system_actor_id() returns uuid language sql stable as $$ select fx.id('system-user') $$;
create trigger mdg_write_fence_aer before insert or delete or update on catalogue.provider_entry_matrix for each row execute function security.mdg_write_fence_trg_v2('aer', 'provider', 'provider_id');
create trigger provider_entry_matrix_0_course_link before insert on catalogue.provider_entry_matrix for each row execute function security.entry_course_link_tg();
create trigger provider_entry_matrix_identity before insert or update on catalogue.provider_entry_matrix for each row execute function security.entry_matrix_identity_tg();

-- the settings as main holds them; a passing validation from today lets the machine decide
insert into pipeline.platform_toolset_settings (toolset_key, key, label, kind, value) values
  ('pipeline', 'aer.matrix_machine_mode', 'fixture', 'number', '2'), ('pipeline', 'aer.matrix_machine_min_confidence', 'fixture', 'number', '0.9'),
  ('pipeline', 'aer.matrix_machine_except_on', 'fixture', 'number', '1'), ('pipeline', 'aer.matrix_machine_audit_pct', 'fixture', 'number', '0'),
  ('pipeline', 'aer.matrix_completion_only_on', 'fixture', 'number', '1'), ('pipeline', 'entry.level_equivalents', 'fixture', 'list', '["BH=BA"]');
insert into pipeline.aer_matrix_machine_validations (passed, validated_at) values (true, now());
insert into ref.countries (id, iso_alpha2, iso_alpha3, name) values (fx.id('second'), 'NP', 'NPL', 'Fixture second home'), (fx.id('third'), 'BT', 'BTN', 'Fixture third home');
insert into ref.study_levels (id, code, name, short_code) values (fx.id('levelbachelor'), 'bachelor', 'Bachelor', 'BA'), (fx.id('levelmasters'), 'masters', 'Masters', 'MA');

create function fx.entry_course(p text, k text, level text) returns void language plpgsql as $$
begin
  perform fx.fee_course(p, k);
  update catalogue.courses set study_level_id = fx.id('level' || level) where id = fx.id(k);
end $$;
-- one finished read of a table on the university's own site, waiting in Layer 4
create function fx.entry_read(p text, r text, page_body text) returns void language plpgsql as $$
begin
  perform fx.page('t-' || r, null, 'https://' || p || '.example.test/entry/' || r, page_body);
  insert into pipeline.entry_matrix_sources (id, provider_id, url, found_via, status, read_via, evidence_id, content_hash)
  values (fx.id('s-' || r), fx.id(p), 'https://' || p || '.example.test/entry/' || r, 'manual', 'read', 'stored', fx.id('t-' || r), fx.sha('t-' || r));
  insert into pipeline.layer4_review_items (id, entity_type, entity_id, field_code, evidence_id) values (fx.id('i-' || r), 'provider', fx.id(p), 'entry_matrix_first_run', fx.id('t-' || r));
  insert into pipeline.entry_matrix_runs (id, provider_id, source_id, content_hash, state, rows_admitted, result, review_item_id, done_at)
  values (fx.id('r-' || r), fx.id(p), fx.id('s-' || r), fx.sha('t-' || r), 'done', 0, '{"completeness": {"status": "complete"}}', fx.id('i-' || r), now());
end $$;
-- one row the read proposed: country, level, qualification, printed grade, its number and scale, and the quote
create function fx.entry_row(r text, k text, cc text, level text, q text, grade text, v numeric, scale text, quote text, conf numeric default 0.95, aud text default 'international') returns void language plpgsql as $$
begin
  insert into catalogue.provider_entry_matrix (id, provider_id, country_id, country_code, study_level_id, level_label, qualification_name, min_grade, min_value, grade_scale, quote, source_url, source_id,
      evidence_id, content_hash, run_id, confidence, audience)
  select fx.id(k), x.provider_id, (select id from ref.countries where iso_alpha2 = cc), cc, (select id from ref.study_levels where code = level), level, q, grade, v, scale, quote, s.url, s.id,
      s.evidence_id, s.content_hash, x.id, conf, aud from pipeline.entry_matrix_runs x join pipeline.entry_matrix_sources s on s.id = x.source_id where x.id = fx.id('r-' || r);
  update pipeline.entry_matrix_runs set rows_admitted = rows_admitted + 1 where id = fx.id('r-' || r);
end $$;
create function fx.entry_admit(r text) returns text language sql as $$ select concat_ws(' ', x->>'outcome', coalesce(x->>'rows', x->>'rule')) from security.aer_matrix_machine_admit_v1(fx.id('i-' || r)) x $$;
create function fx.entry_status(k text) returns text language sql stable as $$ select status from catalogue.provider_entry_matrix where id = fx.id(k) $$;
-- what a student from cc is told: outcome, then each row's qualification, grade and scale (or the course row's text)
create function fx.told(v jsonb) returns text language sql stable as $$
  select concat_ws(': ', v #>> '{item,entry,resolution,outcome}', (select string_agg(concat_ws(' ', coalesce(z->>'qualification', z->>'text'), z->>'min_grade', z->>'scale'), ', ' order by o)
    from jsonb_array_elements(v #> '{item,entry,resolution,rows}') with ordinality t(z, o))) $$;
create function fx.web(k text, cc text) returns text language sql as $$ select fx.told(public.website_v3_course(fx.reg(k), cc)) $$;
create function fx.crm(k text, cc text) returns text language sql as $$ select fx.told(public.zoho_v3_course(fx.reg(k), cc)) $$;
