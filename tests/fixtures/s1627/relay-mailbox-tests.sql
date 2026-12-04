-- CF-247 s1627 executed cases. Runs only inside a rolled-back rehearsal after 20261213084000. Nothing here is kept.
create temp table s1627_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare r jsonb; n int; b text;
begin
  r := security.relay_post_v1('COORD', 'S2-Build', 'TEST-1627-001', 'test', 'request', 'first body');
  insert into s1627_t values (1, 'post stores a relay', (r->>'ok')::boolean and r->>'msg_id' = 'TEST-1627-001' and not coalesce((r->>'duplicate')::boolean, false), r);
  r := security.relay_post_v1('COORD', 'S2-Build', 'TEST-1627-001', 'test', 'request', 'another body');
  insert into s1627_t values (2, 'a repeated msg_id keeps the stored relay and says the body differs', (r->>'duplicate')::boolean and not (r->>'same_body')::boolean
    and (select body from pipeline.chat_relays where msg_id = 'TEST-1627-001') = 'first body', r);
  perform security.relay_post_v1('COORD', 'S2-Build, S2-Dev-C', 'TEST-1627-002', 'test', 'go', 'to two chats');
  perform security.relay_post_v1('COORD', 'ALL', 'TEST-1627-003', 'test', 'request', 'to everyone');
  perform security.relay_post_v1('COORD', 'S2-Dev-B', 'TEST-1627-004', 'test', 'go', 'not for S2-Build');
  select count(*), string_agg(msg_id, ',' order by created_at, id) into n, b from security.relay_inbox_v1('S2-Build') where msg_id like 'TEST-1627-%';
  insert into s1627_t values (3, 'inbox gives the relays to the code, to several codes and to ALL, oldest first', n = 3 and b = 'TEST-1627-001,TEST-1627-002,TEST-1627-003', jsonb_build_object('n', n, 'ids', b));
  select count(*) into n from security.relay_inbox_v1('S2-Build') where msg_id like 'TEST-1627-%';
  insert into s1627_t values (4, 'a second read of the inbox is empty (marked read)', n = 0, jsonb_build_object('n', n));
  select count(*), string_agg(msg_id, ',' order by created_at, id) into n, b from security.relay_inbox_v1('S2-Dev-C') where msg_id like 'TEST-1627-%';
  insert into s1627_t values (5, 'another recipient still has its own unread copy', n = 2 and b = 'TEST-1627-002,TEST-1627-003', jsonb_build_object('n', n, 'ids', b));
  insert into s1627_t values (6, 'first read recorded on the relay', (select read_by = 'S2-Build' and read_at is not null from pipeline.chat_relays where msg_id = 'TEST-1627-002'), null);
  begin perform security.relay_post_v1('', 'S2-Build', 'TEST-1627-005', null, null, 'x'); insert into s1627_t values (7, 'missing sender refused', false, null);
  exception when sqlstate '22023' then insert into s1627_t values (7, 'missing sender refused', true, null); end;
  insert into s1627_t values (8, 'row level security on; no grant to anon or authenticated',
    (select relrowsecurity from pg_class where oid = 'pipeline.chat_relays'::regclass) and not has_table_privilege('anon', 'pipeline.chat_relays', 'select')
    and not has_table_privilege('authenticated', 'pipeline.chat_relays', 'select') and not has_function_privilege('anon', 'security.relay_inbox_v1(text)', 'execute'), null);
end $t$;
