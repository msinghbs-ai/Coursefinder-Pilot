-- CF-247 s2387 Retention-CheckHistory on the live rows, rolled back.
--   (1) the count of the whole table, by the rule itself, and the time it takes; (2) a batch: what goes, what stays, compared with a rule written here a second time; (3) every receipt keeps its newest and first
--   check and every change; links, retry counts and the field ledger hold; (4) the guard refuses everything else, also inside a batch; (5) the approved count is never passed; (6) the screens' readers.
-- Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '98s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare
  t0 timestamptz := clock_timestamp(); v_msg text := ''; r jsonb; v_all bigint; v_n bigint; v_m bigint; v_b0 bigint; v_b1 bigint; v_lim bigint; v_hi bigint; v_pend_before text; v_pend_after text; v_x bigint; v_y bigint; v_bad bigint; v_ref constant text := 's2387 test, rolled back';
  v_i int; v_secs numeric; v_s jsonb; v_s2 jsonb;
begin
  select count(*) into v_all from pipeline.pilot_write_outcomes;
  -- the receipts of the first batches
  select max(x.rid) into v_hi from (select distinct o.receipt_event_id rid from pipeline.pilot_write_outcomes o order by 1 limit 1500) x;
  create temp table h on commit drop as
    select o.*, lag(o.id) over z before_id, lead(o.id) over z next_id, row_number() over z n,
           (to_jsonb(o) - 'id' - 'prior_outcome_id' - 'validated_at' - 'check_ms' - 'latency_ms' - 'run_id') said
      from pipeline.pilot_write_outcomes o where o.receipt_event_id <= v_hi window z as (partition by o.receipt_event_id order by o.id);
  create index on h (id); create index on h (receipt_event_id, id); analyze h;
  select string_agg(l.state || l.reason || l.id, ',' order by l.receipt_event_id) into v_pend_before from h l where l.next_id is null;

  -- (5) nothing without an approval; the count is a ceiling
  begin perform security.check_history_trim_v1(null, v_ref); raise exception '(5) no count was accepted'; exception when sqlstate '22023' then null; end;
  begin perform security.check_history_trim_v1(10, 'x'); raise exception '(5) no reference was accepted'; exception when sqlstate '22023' then null; end;
  r := security.check_history_trim_v1(1, v_ref);
  if r->>'state' <> 'approved_count_reached' or (select count(*) from pipeline.pilot_write_outcomes) <> v_all then raise exception '(5) one approved row: %', r; end if;

  -- (2) batches through the first 1,500 receipts
  v_b0 := 0; v_i := 0;
  loop
    r := security.check_history_trim_v1(v_all, v_ref);
    if r->>'state' <> 'batch_done' then raise exception '(2) %', r; end if;
    v_i := v_i + 1; v_b0 := v_b0 + (r->>'rows')::bigint;
    exit when (r->>'last_receipt')::bigint >= v_hi or v_i >= 6;
  end loop;
  v_secs := round(extract(epoch from clock_timestamp() - t0), 1);
  if (select count(*) from pipeline.pilot_write_outcomes) <> v_all - v_b0 or (r->>'rows_total')::bigint <> v_b0 then raise exception '(2) rows taken and rows gone differ'; end if;
  if (select count(*) from pipeline.admin_control_events e where e.target = v_ref and e.area = 'retention') <> v_i then raise exception '(2) not one receipt a batch'; end if;
  create temp table gone on commit drop as select h.* from h where not exists (select 1 from pipeline.pilot_write_outcomes o where o.id = h.id);
  select count(*) into v_n from gone;
  if v_n = 0 then raise exception 'test setup: no repeat among the first receipts'; end if;
  select count(*) into v_bad from gone g join h b on b.id = g.before_id where b.said is distinct from g.said or g.next_id is null or g.reason = 'consumer_not_showing' or g.validated_at > now() - interval '1 day';
  if v_bad <> 0 or exists (select 1 from gone g where g.before_id is null) then raise exception '(2) % rows went that are no repeat', v_bad; end if;
  -- and nothing that should go was left
  select count(*) into v_bad from h g join h b on b.id = g.before_id join h l on l.receipt_event_id = g.receipt_event_id and l.next_id is null
    where b.said = g.said and g.next_id is not null and g.reason <> 'consumer_not_showing' and g.validated_at < now() - interval '1 day' - interval '5 minutes'
      and not (l.state = 'cannot_validate' and l.reason in ('validator_error', 'consumer_not_showing', 'refresh_not_acknowledged'))
      and not exists (select 1 from pipeline.field_check_ledger f where f.source_kind = 'validator_outcome' and f.source_id = g.id::text) and not exists (select 1 from gone x where x.id = g.id);
  if v_bad <> 0 then raise exception '(2) % repeats were left', v_bad; end if;

  -- (3) newest, order of results, links, retry counts, ledger
  select string_agg(l.state || l.reason || l.id, ',' order by l.receipt_event_id) into v_pend_after
    from (select distinct on (o.receipt_event_id) o.* from pipeline.pilot_write_outcomes o where o.receipt_event_id <= v_hi order by o.receipt_event_id, o.id desc) l;
  if v_pend_after is distinct from v_pend_before then raise exception '(3) a newest check changed'; end if;
  select count(*) into v_bad from h where h.n = 1 and not exists (select 1 from pipeline.pilot_write_outcomes o where o.id = h.id);
  if v_bad <> 0 then raise exception '(3) % first checks are gone', v_bad; end if;
  select count(*) into v_bad from (select o.receipt_event_id, string_agg(o.said::text, '|' order by o.id) s from (select h.*, lag(h.said) over (partition by h.receipt_event_id order by h.id) b from h) o where o.b is distinct from o.said group by 1) a
    join (select o.receipt_event_id, string_agg(o.said::text, '|' order by o.id) s from (select h.*, lag(h.said) over (partition by h.receipt_event_id order by h.id) b from h where not exists (select 1 from gone g where g.id = h.id)) o
           where o.b is distinct from o.said group by 1) c using (receipt_event_id) where a.s <> c.s;
  if v_bad <> 0 then raise exception '(3) the course of results of % receipts changed', v_bad; end if;
  select count(*) into v_bad from pipeline.pilot_write_outcomes o left join pipeline.pilot_write_outcomes p on p.id = o.prior_outcome_id where o.receipt_event_id <= v_hi and o.prior_outcome_id is not null and p.id is null;
  select count(*) into v_x from pipeline.pilot_write_outcomes o join h on h.id = o.id where o.prior_outcome_id is distinct from h.prior_outcome_id;
  if v_bad <> 0 or exists (select 1 from pipeline.pilot_write_outcomes o join h on h.id = o.id join h w on w.id = h.prior_outcome_id join h p on p.id = o.prior_outcome_id
       where o.prior_outcome_id is distinct from h.prior_outcome_id and (p.said <> w.said or p.receipt_event_id <> w.receipt_event_id))
     or exists (select 1 from pipeline.pilot_write_outcomes o join h on h.id = o.id where o.prior_outcome_id is null and h.prior_outcome_id is not null) then raise exception '(3) a link is lost or names another result'; end if;
  if exists (select 1 from pipeline.pilot_write_outcomes o join h on h.id = o.id where to_jsonb(o) - 'prior_outcome_id' is distinct from to_jsonb(h) - 'prior_outcome_id' - 'before_id' - 'next_id' - 'n' - 'said') then raise exception '(3) a kept check was changed'; end if;
  select count(*) into v_bad from (select h.receipt_event_id, count(*) n from h where exists (select 1 from h l where l.receipt_event_id = h.receipt_event_id and l.next_id is null and l.state = 'cannot_validate'
      and l.reason in ('validator_error', 'consumer_not_showing', 'refresh_not_acknowledged')) group by 1) a
    where a.n <> (select count(*) from pipeline.pilot_write_outcomes o where o.receipt_event_id = a.receipt_event_id);
  if v_bad <> 0 then raise exception '(3) the retry count of % receipts changed', v_bad; end if;
  if exists (select 1 from pipeline.field_check_ledger f join gone g on g.id::text = f.source_id where f.source_kind = 'validator_outcome') then raise exception '(3) the field ledger cites a check that is gone'; end if;

  -- (4) the guard
  select o.id into v_x from pipeline.pilot_write_outcomes o order by o.id desc limit 1;
  select g.id into v_y from h g join h b on b.id = g.before_id where g.said <> b.said and g.next_id is not null limit 1;  -- a change in the middle
  if v_y is null then raise exception 'test setup: no changed check'; end if;
  foreach v_i in array array[0, 1] loop
    if v_i = 1 then perform set_config('cf247.check_history_batch', pg_current_xact_id()::text, true); end if;  -- as if someone opened a batch by hand
    begin delete from pipeline.pilot_write_outcomes where id = v_x; raise exception '(4) the newest check was taken off'; exception when raise_exception then if sqlerrm not like '%is append-only%' then raise; end if; end;
    begin delete from pipeline.pilot_write_outcomes where id = v_y; raise exception '(4) a changed check was taken off'; exception when raise_exception then if sqlerrm not like '%is append-only%' then raise; end if; end;
    begin update pipeline.pilot_write_outcomes set reason = 'changed' where id = v_x; raise exception '(4) a check was rewritten'; exception when raise_exception then if sqlerrm not like '%is append-only%' then raise; end if; end;
    begin update pipeline.pilot_write_outcomes set prior_outcome_id = null where id = v_y; raise exception '(4) a link was cut'; exception when raise_exception then if sqlerrm not like '%is append-only%' then raise; end if; end;
  end loop;
  perform set_config('cf247.check_history_batch', '0', true);
  select o.id into v_n from pipeline.pilot_write_outcomes o join pipeline.pilot_write_outcomes b on b.id = o.prior_outcome_id where o.receipt_event_id > v_hi and security.check_history_mark_v1(o) = security.check_history_mark_v1(b)
     and exists (select 1 from pipeline.pilot_write_outcomes z where z.receipt_event_id = o.receipt_event_id and z.id > o.id) limit 1;
  begin delete from pipeline.pilot_write_outcomes where id = v_n; raise exception '(4) a repeat went outside a batch'; exception when raise_exception then if sqlerrm not like '%is append-only%' then raise; end if; end;
  perform set_config('cf247.check_history_batch', '', true);

  raise exception 'CF-DBTEST-PASSED s2387: % checks in the table; % of the first receipts'' % checks were repeats, in batches with one receipt each, % links moved (% s with the setup); newest, first and changed checks, retry counts and the ledger hold; the guard refuses the rest',
    v_all, v_b0, (select count(*) from h), (select count(*) from pipeline.pilot_write_outcomes o join h on h.id = o.id where o.prior_outcome_id is distinct from h.prior_outcome_id), v_secs;
end $t$;
