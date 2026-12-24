-- The start date writer (security.d74_intake_batch_v1) with the live guards on the tables it writes, for the cases that write.
-- Real: the writer, its proofs, the lease functions, the write guards below, the receipt and judgement triggers, the publication revisions.
-- Stand-ins, each named here and nowhere else:
--   proof selection: the page proofs directly, as the live function does when no container or stored proof exists
--   the search document build: one row per course with its live start dates, or a planned failure (fx.publish_fails)
create extension dblink;  -- a second real session on this same scratch cluster, for contention
create function security.d74_intake_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
language sql as $$ select * from security.d74_intake_proofs_v1(p_provider, p_job, p_year) $$;
create function security.d74_proof_ready_v1(uuid, uuid, text, integer) returns boolean language sql as 'select true';

create table fx.publish_fails (course_id uuid);
create table fx.shown (course_id uuid primary key, starts text);
create function search.refresh_course_enrichment_scoped_v1(p_course_ids uuid[], p_apply boolean) returns jsonb language plpgsql as $$
begin
  if exists (select from fx.publish_fails f where f.course_id = any (p_course_ids)) then raise exception 'planned publication failure'; end if;
  insert into fx.shown select c, (select string_agg(i.start_date::text, ',' order by i.start_date) from catalogue.course_intakes i where i.course_id = c and i.status = 'active')
    from unnest(p_course_ids) c on conflict (course_id) do update set starts = excluded.starts;
  return '{}';
end $$;
create function search.refresh_course_documents_v3(boolean) returns jsonb language plpgsql as $$
begin
  perform search.refresh_course_enrichment_scoped_v1(array(select id from catalogue.courses), true);
  return '{"base": {"applied_rows": 1, "changed": 1, "generation": 1}}';
end $$;

create trigger manual_lock_guard before insert or delete or update on catalogue.course_intakes for each row execute function security.manual_fact_guard();
create trigger mdg_write_fence before insert or delete or update on catalogue.course_intakes for each row execute function security.mdg_write_fence_trg_v1();
create trigger course_intake_same_month_guard before insert or update on catalogue.course_intakes for each row execute function security.course_intake_same_month_guard();
create trigger d74_row_judgement_tg after insert on pipeline.d74_row_dispositions for each row execute function security.d74_row_judgement_tg_v1();
create trigger d74_queue_downstream_from_receipt after insert on pipeline.admin_control_events for each row
  when (new.action = 'pilot_write_v1' and new.detail->>'contract' = 'pilot_write_v1' and new.detail->>'by' = 'D74' and new.detail->>'method' in ('row_verified', 'schedule_verified')) execute function security.d74_downstream_receipt_tg_v1();

insert into pipeline.platform_toolset_settings (toolset_key, key, label, kind, value) values ('pipeline', 'd74.intake_reporting_year_ahead', 'fixture', 'number', '2');
insert into pipeline.sources (source_type, system_id, url, label) values ('provider_course_page', fx.id('system'), 'https://example.test', 'fixture');

-- a course whose own page prints one dated start
create function fx.dated(p text, j text, k text, start date, title text default null) returns uuid language plpgsql as $$
begin
  perform fx.course(p, k, coalesce(title, 'Fixture award ' || k));
  return fx.page('pg-' || k, fx.id(k), 'https://' || p || '.example.test/courses/' || k, 'Starts ' || fx.say(start), j,
    jsonb_build_object('cricos', fx.reg(k), 'international_view', true, 'intakes', jsonb_build_array(
      jsonb_build_object('kind', 'dated', 'period', 'Start', 'date', start, 'year', extract(year from start)::int, 'campus', '', 'quote', 'Starts ' || fx.say(start)))));
end $$;
create function fx.write(p text, j text) returns jsonb language sql as $$ select security.d74_intake_batch_v1(fx.id(p), fx.id(j), fx.yr(), 40) $$;
-- what is kept for a course: its live starts, receipts and downstream requests
create function fx.kept(k text) returns text language sql stable as $$
  select concat_ws(' ', coalesce((select string_agg(start_date::text, ',' order by start_date) from catalogue.course_intakes where course_id = fx.id(k) and status = 'active'), 'no-start'),
    'receipts', (select count(*) from pipeline.admin_control_events e where e.detail->>'course_id' = fx.id(k)::text),
    'downstream', (select count(*) from pipeline.d74_downstream_requests d where d.course_id = fx.id(k))) $$;
create function fx.last(k text) returns text language sql stable as $$
  select d.reason from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id where d.course_id = fx.id(k) order by b.created_at desc limit 1 $$;
select dblink_connect('other', format('host=%s dbname=%s user=%s', current_setting('unix_socket_directories'), current_database(), current_user));
-- runs one statement in the second session and returns its first value
create function fx.other(q text) returns text language sql as $$ select x from dblink('other', q) t(x text) limit 1 $$;
create function fx.other_do(q text) returns text language sql as $$ select dblink_exec('other', q) $$;
