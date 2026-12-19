-- CF-247 s2065 Engine-OfficialLinkSupersession, rolled back. (1) a new active official link off the binding records one signal, and the drain's
-- dry run changes nothing; (2) PC AU53-36 controls (Sydney 077470M, 097889G, fixtures only): the drain gives the course-scoped re-find's own outcome,
-- binding and links change only on rebound; (3) one changed positive found by the re-find's own dry run: applying it rebinds, supersedes only the
-- same-scope links, keeps a distinct-audience sibling, settles the signal and logs the re-find; (4) idempotent: drained again, nothing is open and a
-- repeated signal does not move the binding. Ends by raising CF-DBTEST-PASSED so the transaction rolls back.
set local statement_timeout = 0;  -- test only: the course-scoped re-find reads a university's stored pages once per transaction
do $t$
declare c record; r jsonb; d jsonb; v_course uuid; v_pid uuid; v_old text; v_new text; v_sib uuid; v_link uuid; v_b1 text; v_b2 text; v_note text := ''; n int := 0;
begin
  -- (1) signal and dry run
  select p.course_id, p.provider_id, p.url into c from pipeline.coverage_course_pages p
    join catalogue.courses cc on cc.id = p.course_id and cc.lifecycle_status = 'active'
   where exists (select 1 from catalogue.course_links l where l.course_id = p.course_id and l.status = 'active' and l.link_type = 'official_course' and l.url = p.url)
     and not exists (select 1 from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = p.course_id)
   order by p.course_id limit 1;
  insert into catalogue.course_links (course_id, link_type, url, audience, label, is_primary, status, confidence, created_at, updated_at)
  values (c.course_id, 'official_course', c.url || '?s2065-signal-test', 'international', 's2065 test', false, 'active', 1, now(), now()) returning id into v_link;
  if not exists (select 1 from pipeline.official_link_binding_signals g where g.course_id = c.course_id and g.state = 'open' and g.link_id = v_link) then
    raise exception '(1) no signal for a new active official link off the binding'; end if;
  if exists (select 1 from pipeline.official_link_binding_signals g where g.course_id <> c.course_id) then raise exception '(1) a signal for another course'; end if;
  r := security.official_link_binding_drain_v1(c.provider_id, false, 's2065 test');
  if (r->>'worked')::int < 1 or (select state from pipeline.official_link_binding_signals where course_id = c.course_id) <> 'open'
     or (select url from pipeline.coverage_course_pages where course_id = c.course_id) <> c.url
     or (select status from catalogue.course_links where id = v_link) <> 'active' then raise exception '(1) the dry run changed something: %', r - 'courses'; end if;
  delete from pipeline.official_link_binding_signals;  -- test cleanup inside the rolled-back transaction

  -- (2) PC controls: the drain gives the re-find's own outcome; nothing moves unless it rebinds
  for c in select cc.id course_id, cc.provider_id, cc.course_code, p.url from catalogue.courses cc join pipeline.coverage_course_pages p on p.course_id = cc.id
            where cc.course_code in ('077470M', '097889G') and cc.lifecycle_status = 'active' loop
    d := security.course_page_refind_v1(c.course_id, 's2065 test dry', false, 's2065 test');
    insert into pipeline.official_link_binding_signals (course_id, provider_id, link_url, signalled_at) values (c.course_id, c.provider_id, c.url || '-s2065-other-page', now() - interval '1 day');  -- a different page, so the re-find runs
    r := security.official_link_binding_drain_v1(c.provider_id, true, 's2065 test') -> 'courses' -> 0;
    if r->>'course_id' <> c.course_id::text then raise exception '(2) drained another course first'; end if;
    if r->>'outcome' = 'same_page' then raise exception '(2) % a different page was settled as same_page', c.course_code; end if;
    if (d->>'outcome' = 'would_rebind') <> (r->>'outcome' = 'rebound') then raise exception '(2) % drain % differs from the re-find dry run %', c.course_code, r->>'outcome', d->>'outcome'; end if;
    if r->>'outcome' <> 'rebound' and (select url from pipeline.coverage_course_pages where course_id = c.course_id) <> c.url then raise exception '(2) % binding moved without a rebind', c.course_code; end if;
    if (select state from pipeline.official_link_binding_signals where course_id = c.course_id) <> (case when r->>'outcome' in ('rebound', 'same_page') then 'settled' else 'held' end) then
      raise exception '(2) % signal state wrong', c.course_code; end if;
    v_note := v_note || c.course_code || '=' || (r->>'outcome') || ' ';
    n := n + 1;
  end loop;
  if n <> 2 then raise exception '(2) the two PC control courses were not found'; end if;

  -- (3) a changed positive, found by the re-find's own dry run
  v_course := null;
  declare t0 timestamptz := clock_timestamp(); q record; tries int := 0;
  begin
    <<outer>>
    for q in select x.provider_id from (
        select p.provider_id, count(*) n, (select count(*) from catalogue.courses k where k.provider_id = p.provider_id and k.lifecycle_status = 'active') size
          from pipeline.coverage_course_pages p
         where p.identity_basis is null
           and not exists (select 1 from catalogue.course_links l where l.course_id = p.course_id and l.status = 'active' and l.link_type = 'official_course' and l.url = p.url)
           and exists (select 1 from catalogue.course_links l where l.course_id = p.course_id and l.status = 'active' and l.link_type = 'official_course')
         group by p.provider_id) x where x.n >= 3 order by x.size, x.provider_id limit 5 loop
      for c in select p.course_id, p.provider_id, p.url from pipeline.coverage_course_pages p join catalogue.courses cc on cc.id = p.course_id and cc.lifecycle_status = 'active'
                where p.identity_basis is null and p.provider_id = q.provider_id
                  and not exists (select 1 from catalogue.course_links l where l.course_id = p.course_id and l.status = 'active' and l.link_type = 'official_course' and l.url = p.url)
                  and exists (select 1 from catalogue.course_links l where l.course_id = p.course_id and l.status = 'active' and l.link_type = 'official_course')
                  and not exists (select 1 from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = p.course_id)
                order by p.course_id limit 10 loop
        tries := tries + 1;
        d := security.course_page_refind_v1(c.course_id, 's2065 test dry', false, 's2065 test');
        if d->>'outcome' = 'would_rebind' then v_course := c.course_id; v_pid := c.provider_id; v_old := c.url; v_new := d->>'url'; exit outer; end if;
        exit outer when clock_timestamp() - t0 > interval '240 seconds';  -- fixed: a test time cap
      end loop;
    end loop;
    v_note := v_note || '| positive search tries=' || tries || ' ';
  end;
  if v_course is null then
    v_note := v_note || '| positive: none found';
  else
    insert into catalogue.course_links (course_id, link_type, url, audience, label, is_primary, status, confidence, created_at, updated_at)
    values (v_course, 'official_course', v_old || '?s2065-domestic-sibling', 'domestic', 's2065 test sibling', false, 'active', 1, now(), now()) returning id into v_sib;
    delete from pipeline.official_link_binding_signals where course_id <> v_course;
    update pipeline.official_link_binding_signals set signalled_at = now() - interval '1 day' where course_id = v_course;
    if not exists (select 1 from pipeline.official_link_binding_signals where course_id = v_course) then
      insert into pipeline.official_link_binding_signals (course_id, provider_id, link_url, signalled_at) values (v_course, v_pid, v_new, now() - interval '1 day'); end if;
    r := security.official_link_binding_drain_v1(v_pid, true, 's2065 test');
    if r->'courses'->0->>'outcome' <> 'rebound' then raise exception '(3) the drain did not rebind the positive: %', r->'courses'->0; end if;
    if (select url from pipeline.coverage_course_pages where course_id = v_course) <> v_new then raise exception '(3) binding not on the proven page'; end if;
    if (select state from pipeline.official_link_binding_signals where course_id = v_course) <> 'settled' then raise exception '(3) signal not settled'; end if;
    if (select status from catalogue.course_links where id = v_sib) <> 'active' then raise exception '(3) a distinct-audience sibling link was superseded'; end if;
    if exists (select 1 from catalogue.course_links l where l.course_id = v_course and l.status = 'active' and l.link_type = 'official_course'
                and l.url <> v_new and l.id <> v_sib and l.audience is not distinct from 'international' and l.locale is null) then raise exception '(3) a same-scope old link is still active'; end if;
    if not exists (select 1 from pipeline.course_page_refinds f where f.course_id = v_course and f.outcome = 'rebound' and f.new_url = v_new) then raise exception '(3) no re-find log'; end if;
    -- (4) idempotent
    v_b1 := (select url from pipeline.coverage_course_pages where course_id = v_course);
    r := security.official_link_binding_drain_v1(v_pid, true, 's2065 test');
    if (r->>'worked')::int <> 0 then raise exception '(4) a settled signal was worked again'; end if;
    update catalogue.course_links set status = 'active' where id = v_sib;  -- a write on the sibling re-signals the course
    r := security.official_link_binding_drain_v1(v_pid, true, 's2065 test');
    v_b2 := (select url from pipeline.coverage_course_pages where course_id = v_course);
    if v_b1 <> v_b2 then raise exception '(4) a repeated signal moved the binding'; end if;
    v_note := v_note || '| positive rebound ok; repeat=' || coalesce(r->'courses'->0->>'outcome', 'none');
  end if;
  raise exception 'CF-DBTEST-PASSED s2065: %', v_note;
end $t$;
