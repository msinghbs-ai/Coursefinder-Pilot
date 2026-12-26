-- CF-247 s2199 Evidence-ApprovedAddress (COORD-S1 release 231 §6; release 247 §3), rolled back. No university, address or host is written here: the
-- provider and its embedding page are taken from a live stored own-host copy, and the approved address is an invented one on a reserved name
-- (.invalid), set and read inside this transaction only. No capture is sent: the invented address carries a language query parameter, so once the
-- host gate passes the capture is held (HELD:NOT_ENGLISH, D41) before anything is reserved or submitted.
--   (1) the set route refuses an address on the provider's own hosts, an embedding page off its hosts, and a stored copy of another page;
--   (2) before approval, the capture gate refuses the address and provider_page_host_v1 answers 'unknown_host';
--   (3) after approval: the exact address passes the capture gate, answers 'own', and the fragment is ignored; another path on the same host
--       is still refused by the gate and still 'unknown_host' (the host is never opened); another provider gets nothing;
--   (1b) release 248 §2: it refuses no approval date, a future approval date, a blank linking line and a line naming another host;
--   (4) after withdrawal: the gate refuses it again and it answers 'unknown_host'; both changes are logged.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_p uuid; v_other uuid; v_ev uuid; v_page text; v_own text; v_addr text := 'https://s2199-fixture.invalid/doc/fees-2027?lang=en';
        v_res jsonb; v_id bigint; v_refused boolean; v_err text;
        v_line text := '<a href="https://s2199-fixture.invalid/doc/fees-2027?lang=en">Fees 2027 (PDF)</a>';
begin
  -- a provider with a stored copy of a page on its own hosts
  select e.entity_id, e.id, e.source_url into v_p, v_ev, v_page
    from pipeline.evidence_artifacts e
   where e.entity_id is not null and e.source_url ~* '^https://' and e.metadata->>'kind' = 'ondemand_crawl_page'
     and security.provider_page_host_v1(e.entity_id, e.source_url) = 'own'
   order by e.created_at desc limit 1;
  if v_p is null then raise exception 's2199: no own-host stored copy to test with'; end if;
  select p.id into v_other from catalogue.providers p where p.id <> v_p order by p.id limit 1;
  v_own := 'https://' || (security.provider_hosts_v1(v_p))[1] || '/s2199-fixture';

  -- (1) refusals of the set route
  v_refused := false; begin perform security.evidence_approved_address_set_v1(v_p, v_own, v_page, v_ev, v_line, 'test approval words', current_date - 1, 'test reason words', 's2199 test');
  exception when others then v_refused := sqlerrm like '%own hosts; no exception%'; end;
  if not v_refused then raise exception 's2199 (1): an own-host address was accepted'; end if;
  v_refused := false; begin perform security.evidence_approved_address_set_v1(v_p, v_addr, 'https://s2199-other.invalid/page', v_ev, v_line, 'test approval words', current_date - 1, 'test reason words', 's2199 test');
  exception when others then v_refused := sqlerrm like '%embedding page%not on the provider''s own hosts%'; end;
  if not v_refused then raise exception 's2199 (1): an embedding page off the provider''s hosts was accepted'; end if;
  v_refused := false; begin perform security.evidence_approved_address_set_v1(v_p, v_addr, v_own, v_ev, v_line, 'test approval words', current_date - 1, 'test reason words', 's2199 test');
  exception when others then v_refused := sqlerrm like '%is not the provider''s copy of the embedding page%'; end;
  if not v_refused then raise exception 's2199 (1): a stored copy of another page was accepted'; end if;

  -- (1b) release 248 §2: the approval date and the linking line
  v_refused := false; begin perform security.evidence_approved_address_set_v1(v_p, v_addr, v_page, v_ev, v_line, 'test approval words', null, 'test reason words', 's2199 test');
  exception when others then v_refused := sqlerrm like '%give the approval date%'; end;
  if not v_refused then raise exception 's2199 (1b): no approval date was accepted'; end if;
  v_refused := false; begin perform security.evidence_approved_address_set_v1(v_p, v_addr, v_page, v_ev, v_line, 'test approval words', current_date + 2, 'test reason words', 's2199 test');
  exception when others then v_refused := sqlerrm like '%approval date%is in the future%'; end;
  if not v_refused then raise exception 's2199 (1b): a future approval date was accepted'; end if;
  v_refused := false; begin perform security.evidence_approved_address_set_v1(v_p, v_addr, v_page, v_ev, '   ', 'test approval words', current_date - 1, 'test reason words', 's2199 test');
  exception when others then v_refused := sqlerrm like '%line of the stored page that links the address%'; end;
  if not v_refused then raise exception 's2199 (1b): a blank linking line was accepted'; end if;
  v_refused := false; begin perform security.evidence_approved_address_set_v1(v_p, v_addr, v_page, v_ev, '<a href="https://s2199-other.invalid/doc">Fees</a>', 'test approval words', current_date - 1, 'test reason words', 's2199 test');
  exception when others then v_refused := sqlerrm like '%linking line does not name the approved address''s host%'; end;
  if not v_refused then raise exception 's2199 (1b): a line naming another host was accepted'; end if;

  -- (2) before approval
  if security.provider_page_host_v1(v_p, v_addr) <> 'unknown_host' then raise exception 's2199 (2): the address is % before approval', security.provider_page_host_v1(v_p, v_addr); end if;
  v_refused := false; begin perform security.ondemand_page_capture_v2(v_p, v_addr, 's2199 rolled-back test');
  exception when others then v_refused := sqlerrm like '%is not one of the provider''s hosts%'; end;
  if not v_refused then raise exception 's2199 (2): the capture gate took an unapproved address'; end if;

  -- (3) approved
  v_res := security.evidence_approved_address_set_v1(v_p, v_addr, v_page, v_ev, v_line, 'test approval words', current_date - 1, 'test reason words', 's2199 test');
  v_id := (v_res->>'id')::bigint;
  if not exists (select 1 from pipeline.evidence_approved_addresses a where a.id = v_id and a.approved_on = current_date - 1 and a.embedding_line = v_line) then
    raise exception 's2199 (3): the approval date or the linking line was not kept'; end if;
  if not security.evidence_approved_address_v1(v_p, v_addr || '#section') then raise exception 's2199 (3): the fragment changed the match'; end if;
  if security.provider_page_host_v1(v_p, v_addr) <> 'own' then raise exception 's2199 (3): the approved address is not own'; end if;
  v_res := security.ondemand_page_capture_v2(v_p, v_addr, 's2199 rolled-back test');
  if v_res->>'state' <> 'refused' or v_res->>'refused' not like 'HELD:NOT_ENGLISH%' then raise exception 's2199 (3): the capture gate answered %', v_res; end if;
  if security.provider_page_host_v1(v_p, 'https://s2199-fixture.invalid/other') <> 'unknown_host' then raise exception 's2199 (3): another path on the host is not unknown_host'; end if;
  v_refused := false; begin perform security.ondemand_page_capture_v2(v_p, 'https://s2199-fixture.invalid/other', 's2199 rolled-back test');
  exception when others then v_refused := sqlerrm like '%is not one of the provider''s hosts%'; end;
  if not v_refused then raise exception 's2199 (3): the gate opened the host'; end if;
  if security.evidence_approved_address_v1(v_other, v_addr) then raise exception 's2199 (3): another provider got the approval'; end if;
  if (security.provider_hosts_v1(v_p) @> array['s2199-fixture.invalid']) then raise exception 's2199 (3): the host entered provider_hosts_v1'; end if;

  -- (4) withdrawn
  v_res := security.evidence_approved_address_withdraw_v1(v_id, 'test withdrawal reason', 's2199 test');
  if not (v_res->>'changed')::boolean then raise exception 's2199 (4): withdraw changed nothing'; end if;
  if security.provider_page_host_v1(v_p, v_addr) <> 'unknown_host' then raise exception 's2199 (4): a withdrawn address is still own'; end if;
  v_refused := false; begin perform security.ondemand_page_capture_v2(v_p, v_addr, 's2199 rolled-back test');
  exception when others then v_refused := sqlerrm like '%is not one of the provider''s hosts%'; end;
  if not v_refused then raise exception 's2199 (4): the gate took a withdrawn address'; end if;
  if (select count(*) from pipeline.admin_control_events c where c.area = 'evidence_approved_address' and c.target = 'approved_address:' || v_id) <> 2 then
    raise exception 's2199 (4): approve and withdraw are not both logged'; end if;
  raise exception 'CF-DBTEST-PASSED s2199 evidence approved address: (1) (1b) (2) (3) (4) all held';
end $t$;
