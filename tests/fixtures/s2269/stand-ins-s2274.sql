-- CF-247 s2274: stand-ins beside stand-ins.sql for the page data chain spec (a scratch database only, never a Supabase project).
create table pipeline.reader_rule_keys(field text, rule_key text, help text);
create table pipeline.aer_table_mappings(id uuid default gen_random_uuid(), provider_id uuid, source_id uuid, url_like text, version int, mapping jsonb, state text default 'trial');
create table pipeline.reader_submissions(job_id uuid, provider_ids uuid[], route text, pilot_tag text, items int, reader_version text, requested_by text, reason text);
create table catalogue.providers(id uuid, country_id uuid);
create table pipeline.sent(fn text, body jsonb);
create function pipeline.svc_pilot_submit_nonce(f text, b jsonb) returns void language sql as 'insert into pipeline.sent values($1,$2)';
create function public.svc_aer_qualifications_v1() returns jsonb language sql as 'select ''{"on":false}''::jsonb';
create function public.svc_entry_country_refs_v1() returns jsonb language sql as 'select ''[]''::jsonb';
create function security.toolset_setting(text,text) returns jsonb language sql as 'select null::jsonb';
alter table pipeline.reader_job_results add column reader_version text default 'entry-tables-v1@x#b1#y';  -- the confirmed build of the stand-ins
