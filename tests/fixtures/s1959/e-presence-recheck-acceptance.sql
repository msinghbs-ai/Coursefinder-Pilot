-- Guards: Engine-V74 E acceptance (Engine-BoundedIntakePresenceWake conditions 1-7) for s1959, disposable local copy only; never run on a live project.
\set ON_ERROR_STOP 1
-- disposable local copy only (Engine-V74 E acceptance on canon_e)
create or replace function public.e_tick() returns jsonb language plpgsql as $f$ declare t timestamptz := clock_timestamp(); r jsonb;
begin r := to_jsonb(security.admit_ready_tick_v1()); return jsonb_build_object('ms', (extract(epoch from clock_timestamp()-t)*1000)::int); exception when others then return jsonb_build_object('error', left(sqlerrm,160)); end $f$;
update pipeline.engine_provider_controls set paused = true;  -- keep admission writers from acting; presence and recheck steps run before them
select 'tick 1', public.e_tick();
select 'examined after tick 1 (<=200)', count(*) from pipeline.admit_ready_items where presence_checked_at is not null;
select 'tick 2', public.e_tick();
select 'examined after tick 2 (<=400)', count(*) from pipeline.admit_ready_items where presence_checked_at is not null;
-- condition 2: a full rotation, then nothing re-checked while intakes are unchanged
do $$ begin for k in 1..8 loop perform security.admit_ready_tick_v1(); end loop; end $$;
select 'examined after 10 ticks', count(*) filter (where presence_checked_at is not null), count(*) from pipeline.admit_ready_items where field='intakes' and state in ('not_lacking','already_filled') and reporting_year=2027;
create temp table snap as select id, presence_input_rev from pipeline.admit_ready_items where presence_checked_at is not null;
select 'tick 11', public.e_tick();
select 'rev changed for unchanged courses (expect 0)', count(*) from pipeline.admit_ready_items i join snap s using (id) where i.presence_input_rev is distinct from s.presence_input_rev;
-- condition 1 and 3: a NO_WRITER_ROW key gets one recheck; the settlement detail replaced on re-hold does not reset it
create temp table k as select id from pipeline.admit_ready_items where state = 'held' order by id limit 3;
update pipeline.admit_ready_items set reason = 'NO_WRITER_ROW', row_recheck_count = 0, settle_detail = '{}' where id in (select id from k);
select 'tick 12', public.e_tick();
select 'rechecked once', count(*) filter (where row_recheck_count = 1), count(*) filter (where state = 'ready') from pipeline.admit_ready_items where id in (select id from k);
update pipeline.admit_ready_items set state = 'held', reason = 'NO_WRITER_ROW', settle_detail = jsonb_build_object('settled','again') where id in (select id from k);  -- re-hold replaces the detail
select 'tick 13', public.e_tick();
select 'not reclaimed after re-hold (expect 0 ready, count still 1)', count(*) filter (where state = 'ready'), max(row_recheck_count) from pipeline.admit_ready_items where id in (select id from k);
-- condition 7: containment at 0 stops the presence step; restoring finds a genuinely missing key
create temp table g as select id, course_id from pipeline.admit_ready_items where field='intakes' and state in ('not_lacking','already_filled') and reporting_year=2027 and course_id is not null order by id limit 1;
update pipeline.platform_toolset_settings set value = to_jsonb(0) where key = 'admit.presence_wake_per_run';
update catalogue.course_intakes set status = 'withdrawn' where course_id = (select course_id from g) and intake_year = 2027 and status = 'active';  -- its intakes change: the key's start may now be missing
update pipeline.admit_ready_items set presence_checked_at = null where id = (select id from g);
select 'tick 14 (wake off)', public.e_tick();
select 'key while off (expect unchanged state)', state from pipeline.admit_ready_items where id = (select id from g);
update pipeline.platform_toolset_settings set value = to_jsonb(50) where key = 'admit.presence_wake_per_run';
select 'tick 15 (restored)', public.e_tick();
select 'key after restore', state, presence_offers, security.admit_key_missing_v1(i.course_id, 'intakes', 2027, i.source, i.source_row_id) missing from pipeline.admit_ready_items i where id = (select id from g);
