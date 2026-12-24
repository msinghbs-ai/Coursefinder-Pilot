-- T13 (a locked field, its siblings, and a role that may not): a person has set a course's fee by hand. No writer or undo route changes it; the course's
-- start date and the course beside it go on; and the edit route itself refuses anyone below its role. On top of fee.sql.
-- Stand-ins: the start date proof selection and consumer read-back (as in t09.sql); after an edit, the screen's own re-read and the closing of review items.
create function security.d74_intake_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
language sql as $$ select * from security.d74_intake_proofs_v1(p_provider, p_job, p_year) $$;
create function security.intake_readback_v1(uuid) returns jsonb language sql as $$ select '{"class": "fixture"}'::jsonb $$;
create function public.admin_course_edit_read(uuid) returns jsonb language sql as $$ select '{"saved": true}'::jsonb $$;
create function security.manual_close_layer4(uuid, text) returns void language sql as $$ select $$;
create trigger manual_lock_guard before insert or delete or update on catalogue.course_intakes for each row execute function security.manual_fact_guard();
create trigger mdg_write_fence before insert or delete or update on catalogue.course_intakes for each row execute function security.mdg_write_fence_trg_v1();
create trigger manual_locks_mutex before insert or delete or update on pipeline.manual_locks for each row execute function security.manual_locks_mutex_trg_v1();
insert into pipeline.sources (id, source_type, system_id, url, label) values (fx.id('src-manual'), 'manual_entry', fx.id('system'), 'https://example.test', 'fixture');
insert into search.enrichment_source_gates (projection_code, domain_code, source_id, gate_status, approval_ref) values ('courses', 'provider_current_tuition', fx.id('src-manual'), 'approved', 'fixture');

-- the signed-in person, by role
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('fx.user', true), '')::uuid $$;
insert into security.roles (code, name, rank, status) values ('viewer', 'fixture', 1, 'active'), ('counsellor', 'fixture', 2, 'active'), ('curator', 'fixture', 3, 'active');
insert into security.user_roles (user_id, role_code) select fx.id(r), r from unnest(array['viewer', 'counsellor', 'curator']) r;
insert into security.user_roles (user_id, role_code, expires_at) values (fx.id('former'), 'curator', now() - interval '1 day');
create function fx.edit(who text, k text, action text, args jsonb) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('fx.user', coalesce(fx.id(who)::text, ''), true);
  begin r := public.admin_course_edit(fx.id(k), action, args)->>'saved'; exception when others then r := sqlstate || ' ' || sqlerrm; end;
  perform set_config('fx.user', '', true), set_config('cf.manual_edit', '', true);
  return r;
end $$;

-- a page printing a fee and a start date; job j reads it
create function fx.both(p text, j text, k text, c text, a text) returns void language plpgsql as $$
declare q text := 'International tuition ' || fx.yr() || ': A$' || a || ' per year'; s text := 'Starts ' || fx.say(fx.d(3, 1));
begin
  perform fx.fee_page(p, j, k, c, q, replace(a, ',', ''), 'year', fx.yr(), q || ' ' || s);
  update pipeline.reader_job_results set output = output || jsonb_build_object('intake_status', 'read', 'intakes', jsonb_build_array(jsonb_build_object('kind', 'dated', 'period', 'Start', 'date', fx.d(3, 1),
    'year', fx.yr(), 'campus', '', 'quote', s))) where evidence_id = fx.id(c) and route = 'fields_v1';
end $$;
create function fx.live(k text) returns text language sql stable as $$
  select fx.fee_kept(k) || ' + ' || coalesce((select string_agg(start_date::text, ',') from catalogue.course_intakes where course_id = fx.id(k) and status = 'active'), 'no-start') $$;
create function fx.asks(k text) returns text language sql stable as $$
  select count(*) || ' ' || coalesce(sum(seen_count), 0) || ' ' || coalesce(string_agg(distinct proposed->>'amount', ','), 'none') from pipeline.locked_field_updates where course_id = fx.id(k) and status = 'open' $$;

select fx.fee_provider('p1'), fx.fee_course('p1', 'c1'), fx.fee_course('p1', 'c2'), fx.job('p1', 'j1');
select fx.is('T13.1 no one signed in: refused', fx.edit(null, 'c1', 'set_tuition', jsonb_build_object('amount', '39000', 'fee_year', fx.yr())), '42501 Curator role or above required');
select fx.is('T13.1 a viewer, a counsellor and a former curator: refused', concat_ws(', ', fx.edit('viewer', 'c1', 'set_tuition', '{"amount": "39000"}'), fx.edit('counsellor', 'c1', 'set_tuition', '{"amount": "39000"}'),
  fx.edit('former', 'c1', 'set_tuition', '{"amount": "39000"}')), '42501 Curator role or above required, 42501 Curator role or above required, 42501 Curator role or above required');
select fx.is('T13.1 nothing was written, locked or logged', fx.live('c1') || ' ' || (select count(*) from pipeline.manual_locks) || ' ' || (select count(*) from pipeline.manual_edit_log), 'no-fee + no-start 0 0');
select fx.is('T13.2 a curator sets the fee by hand', fx.edit('curator', 'c1', 'set_tuition', jsonb_build_object('amount', '39000', 'fee_year', fx.yr())), 'true');
select fx.is('T13.2 it is live, locked and logged with who did it', fx.fee_kept('c1') || ' | ' || (select field || ' ' || mode || ' ' || (set_by = fx.id('curator')) from pipeline.manual_locks) || ' | ' || (select action || ' ' || (actor = fx.id('curator')) from pipeline.manual_edit_log),
  '0 AUD 39000 annual international | tuition value true | set_tuition true');
select fx.is('T13.2 a curator may not archive the course', fx.edit('curator', 'c1', 'archive', '{}'), '42501 PIM Operator role or above required');

select fx.both('p1', 'j1', 'c1', 'c1-a', '43,210'), fx.both('p1', 'j1', 'c2', 'c2-a', '43,210');
select fx.is('T13.3 D74: the course beside it is written', (fx.fee_write('p1', 'j1'))->>'written', '1');
select fx.is('T13.3 the locked fee is held with its own reason and stays', fx.fee_last('c1') || ' ' || fx.fee_kept('c1'), 'NATIVE_FEE_LOCK_OR_FENCE 0 AUD 39000 annual international');
select fx.is('T13.3 the new amount is put to a person', fx.asks('c1'), '1 1 43210.00');
select fx.is('T13.4 the lock holds that field only: both start dates are written', (security.d74_intake_batch_v1(fx.id('p1'), fx.id('j1'), fx.yr(), 40))->>'written', '2');
select fx.is('T13.4 the two courses now', fx.live('c1') || ' / ' || fx.live('c2'), '0 AUD 39000 annual international + ' || fx.d(3, 1) || ' / 0 AUD 43210 annual international + ' || fx.d(3, 1));

-- Admit now, with a newer reading of both pages
select fx.job('p1', 'j2'), fx.both('p1', 'j2', 'c1', 'c1-b', '44,320'), fx.both('p1', 'j2', 'c2', 'c2-b', '44,320');
select fx.is('T13.5 Admit now: the same, the sibling is updated', security.reader_job_admit_fees_v1(fx.id('j2'))->>'counts', '{"admitted": 1, "held:refused_by_lock_or_fence": 1}');
select fx.is('T13.5 the locked fee stays; the sibling moves', fx.fee_kept('c1') || ' / ' || fx.fee_kept('c2'), '0 AUD 39000 annual international / 0 AUD 44320 annual international');
select security.reader_job_admit_fees_v1(fx.id('j2'));
select fx.is('T13.5 each new amount is one open question, however often it is read', (select string_agg(proposed->>'amount' || ' ' || (seen_count > 0), ', ' order by proposed->>'amount') from pipeline.locked_field_updates where course_id = fx.id('c1')), '43210.00 true, 44320.00 true');

-- the governed undo routes, and a plain write by the service
create function fx.fee_id(k text) returns uuid language sql stable as $$ select id from catalogue.course_fees where course_id = fx.id(k) and status = 'active' $$;
select fx.is('T13.6 the withdrawal route refuses it', security.value_withdraw_v1('catalogue.course_fees', array[fx.fee_id('c1')], 'the fixture tries it', 'fixture')#>>'{rows,0,why}', 'locked');
update catalogue.course_fees set amount = 1 where id = fx.fee_id('c1');
delete from catalogue.course_fees where id = fx.fee_id('c1');
select fx.is('T13.6 a plain change or removal does nothing', fx.fee_kept('c1'), '0 AUD 39000 annual international');
select fx.is('T13.6 both consumers answer the fee set by hand', fx.website('c1') || ' / ' || fx.zoho('c1'), '0 AUD 39000 annual / 0 AUD 39000 annual');

-- a fee a person removed: no writer puts one back
select fx.fee_course('p1', 'c3');
select fx.is('T13.7 a curator removes the fee', fx.edit('curator', 'c3', 'remove_tuition', '{}'), 'true');
select fx.is('T13.7 and the removal is locked', (select mode from pipeline.manual_locks where entity_id = fx.id('c3')), 'removed');
select fx.job('p1', 'j3'), fx.both('p1', 'j3', 'c3', 'c3-a', '43,210');
select fx.fee_write('p1', 'j3'), security.reader_job_admit_fees_v1(fx.id('j3'));
select fx.is('T13.7 neither writer puts one back', fx.fee_kept('c3') || ' ' || fx.fee_last('c3') || ' ' || fx.website('c3'), 'no-fee NATIVE_FEE_LOCK_OR_FENCE no-fee');

-- releasing the lock is a role's act too; after it the field is ordinary again
select fx.is('T13.8 a viewer may not release the lock', fx.edit('viewer', 'c1', 'release', '{"field": "tuition"}') || ' ' || (select count(*) from pipeline.manual_locks where entity_id = fx.id('c1')), '42501 Curator role or above required 1');
select fx.is('T13.8 a curator may', fx.edit('curator', 'c1', 'release', '{"field": "tuition"}'), 'true');
select fx.is('T13.8 the value set by hand stays until a page proves another', fx.fee_kept('c1'), '0 AUD 39000 annual international');
select fx.job('p1', 'j4'), fx.both('p1', 'j4', 'c1', 'c1-c', '45,430');
select fx.is('T13.9 then the printed fee is written', security.reader_job_admit_fees_v1(fx.id('j4'))->>'counts', '{"admitted": 1}');
select fx.is('T13.9 and shown by both consumers', fx.website('c1') || ' / ' || fx.zoho('c1'), '0 AUD 45430 annual / 0 AUD 45430 annual');
select fx.is('T13.9 every act by hand is on record', (select string_agg(action, ', ' order by id) from pipeline.manual_edit_log where entity_id = fx.id('c1')), 'set_tuition, release');
