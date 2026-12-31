-- Guards: CF-247 s2381 AdmitNow-Scholarships (S2-BUILD-FINISH-V743 §8c item 3). Run after its own migration, then rolled back.
-- No university, award or value is written here: a university of Australia and one of New Zealand or Canada are picked at run time.
--   (A) a preview asks and writes nothing, for both universities and both steps;
--   (B) step read asks for this university's due pages only, no more than the limit, and a second call does not ask for the same pages again;
--   (C) step publish publishes exactly this university's awards that pass every check, with one receipt each that names the way back; another university's
--       award that passes is left as it is; a second call publishes nothing;
--   (D) with automatic publishing off nothing is published; an award shown that fails a check is counted and stays;
--   (E) an unknown lane, an unknown step and a caller without the service role are refused.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh): the request to the worker goes out only on commit. No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_au uuid; v_oth uuid; u uuid; st text; r jsonb; v_ev bigint; v_req bigint; v_pub bigint; v_a uuid; v_b uuid; v_bprov uuid; v_shown bigint; v_n int; v_m int;
begin
  select s.provider_id into v_au from scholarship.scholarships s join catalogue.providers p on p.id = s.provider_id and p.lifecycle_status = 'active' join ref.countries c on c.id = p.country_id and c.iso_alpha2 = 'AU'
    join pipeline.scholarship_pages sp on sp.scholarship_id = s.id and sp.next_read_at <= now() and sp.attempts < 5
   where s.lifecycle_status = 'active' and not security.provider_sch_search_off_v1(p.id) and not exists (select 1 from security.provider_hidden_v1 h where h.provider_id = p.id)
   group by 1 having count(*) between 3 and 25 order by count(*) desc, 1 limit 1;
  select s.provider_id into v_oth from scholarship.scholarships s join catalogue.providers p on p.id = s.provider_id and p.lifecycle_status = 'active' join ref.countries c on c.id = p.country_id and c.iso_alpha2 <> 'AU'
   where s.lifecycle_status = 'active' and not security.provider_sch_search_off_v1(p.id) and not exists (select 1 from security.provider_hidden_v1 h where h.provider_id = p.id)
   group by 1 order by count(*), 1 limit 1;
  if v_au is null or v_oth is null then raise exception 's2381 setup: no university (% / %)', v_au, v_oth; end if;

  -- (A)
  foreach u in array array[v_au, v_oth] loop
    foreach st in array array['read', 'publish'] loop
      select count(*) into v_ev from pipeline.admin_control_events; select count(*) into v_req from pipeline.scholarship_pages where requested_at is not null;
      r := public.svc_scholarships_admit_now_v1('uniadmit', u, st);
      if (r ->> 'preview')::boolean is not true or (r ->> 'done')::int <> 0 or (select count(*) from pipeline.admin_control_events) <> v_ev
         or (select count(*) from pipeline.scholarship_pages where requested_at is not null) <> v_req then raise exception 's2381 (A): a preview did something: %', r; end if;
    end loop;
  end loop;

  -- (B)
  r := public.svc_scholarships_admit_now_v1('uniadmit', v_au, 'read', false); v_n := (r ->> 'done')::int;
  if v_n < 1 or v_n > 40 then raise exception 's2381 (B): % pages asked: %', v_n, r; end if;
  if (select count(*) from pipeline.scholarship_pages sp where sp.requested_at = now()) <> v_n
     or exists (select 1 from pipeline.scholarship_pages sp join scholarship.scholarships s on s.id = sp.scholarship_id where sp.requested_at = now() and s.provider_id <> v_au) then
    raise exception 's2381 (B): pages of another university, or a wrong count'; end if;
  select count(*) into v_m from pipeline.scholarship_pages sp join scholarship.scholarships s on s.id = sp.scholarship_id
   where s.provider_id = v_au and s.lifecycle_status = 'active' and sp.next_read_at <= now() and sp.attempts < 5 and sp.requested_at is distinct from now();
  r := public.svc_scholarships_admit_now_v1('uniadmit', v_au, 'read', false);
  if (r ->> 'done')::int > v_m then raise exception 's2381 (B): a page was asked twice: %', r; end if;

  -- (C) an award that passes, made unshown, for this university; another university's beside it
  select f.scholarship_id into v_a from security.scholarship_publishability_v1() f join scholarship.scholarships s on s.id = f.scholarship_id join catalogue.providers p on p.id = s.provider_id and p.lifecycle_status = 'active'
   where f.publishable and s.publication_status = 'published' and not security.provider_sch_search_off_v1(s.provider_id) and not exists (select 1 from security.provider_hidden_v1 h where h.provider_id = s.provider_id)
     and not exists (select 1 from security.layer4_search_blocked_scholarships b where b.scholarship_id = s.id) order by 1 limit 1;
  select s.provider_id into u from scholarship.scholarships s where s.id = v_a;
  select f.scholarship_id into v_b from security.scholarship_publishability_v1() f join scholarship.scholarships s on s.id = f.scholarship_id where f.publishable and s.publication_status = 'published' and s.provider_id <> u order by 1 limit 1;
  update scholarship.scholarships set publication_status = 'unpublished' where id = any (array[v_a, v_b]);
  select count(*) into v_shown from scholarship.scholarships s where s.provider_id = u and s.publication_status = 'published';
  r := public.svc_scholarships_admit_now_v1('uniadmit', u, 'publish', true); v_n := (r #>> '{publish,may_be_published}')::int;
  if v_n < 1 then raise exception 's2381 (C): the award is not offered: %', r; end if;
  -- (D) automatic publishing off
  update pipeline.scholarship_layer_settings set value = 0 where key = 'auto_publish';
  if security.scholarship_setting('auto_publish', 0) >= 1 then raise exception 's2381 setup: auto_publish is held elsewhere'; end if;
  r := public.svc_scholarships_admit_now_v1('uniadmit', u, 'publish', false);
  if (r ->> 'done')::int <> 0 or (select publication_status from scholarship.scholarships where id = v_a) = 'published' then raise exception 's2381 (D): published while off: %', r; end if;
  update pipeline.scholarship_layer_settings set value = 1 where key = 'auto_publish';
  -- (C) again
  r := public.svc_scholarships_admit_now_v1('uniadmit', u, 'publish', false);
  if (r ->> 'done')::int <> v_n or (select publication_status from scholarship.scholarships where id = v_a) <> 'published' then raise exception 's2381 (C): % published for %', r ->> 'done', v_n; end if;
  if (select publication_status from scholarship.scholarships where id = v_b) = 'published' then raise exception 's2381 (C): another university''s award was published'; end if;
  if (select count(*) from pipeline.admin_control_events e where e.created_at >= now() and e.action = 'scholarship_admit_now_publish' and e.detail ->> 'contract' = 'pilot_write_v1'
        and e.detail #>> '{reverse,publication_status}' is not null) <> v_n then raise exception 's2381 (C): not one receipt an award'; end if;
  if (select count(*) from scholarship.scholarships s where s.provider_id = u and s.publication_status = 'published') <> v_shown + v_n then raise exception 's2381 (D): an award was taken off'; end if;
  r := public.svc_scholarships_admit_now_v1('uniadmit', u, 'publish', false);
  if (r ->> 'done')::int <> 0 then raise exception 's2381 (C): a second call published again: %', r; end if;

  -- (E)
  begin perform public.svc_scholarships_admit_now_v1('no such lane', u); raise exception 's2381 (E): an unknown lane'; exception when insufficient_privilege then null; end;
  begin perform public.svc_scholarships_admit_now_v1('uniadmit', u, 'discover'); raise exception 's2381 (E): an unknown step'; exception when invalid_parameter_value then null; end;
  if has_function_privilege('authenticated', 'public.svc_scholarships_admit_now_v1(text,uuid,text,boolean)', 'execute') then raise exception 's2381 (E): open to signed-in users'; end if;
  raise exception 'CF-DBTEST-PASSED s2381: %', r;
end $t$;
