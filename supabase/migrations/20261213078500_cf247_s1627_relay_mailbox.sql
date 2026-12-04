-- CF-247 s1627 (S2-Build, 5 Dec 2026; COORD-20261205-054 (5), at the Platform Admin's request to end the copy-and-paste of relays): a relay
--   mailbox in the database. Each chat posts its relay with security.relay_post_v1 and reads its inbox with security.relay_inbox_v1 at the start of
--   each turn; the Platform Admin only says "check the mailbox".
--   (a) pipeline.chat_relays: one row per relay (msg_id unique), from and to codes (to may name several, comma-separated, or ALL), re, type, body,
--       created_at, and the first read (read_at, read_by). pipeline.chat_relay_reads keeps each recipient's own read, so a relay to several chats is
--       unread for each until that chat reads it.
--   (b) security.relay_post_v1(from, to, msg_id, re, type, body): stores the relay once; posting the same msg_id again returns the stored row and
--       says whether the body matched (never overwrites).
--   (c) security.relay_inbox_v1(code): the relays addressed to that code (or ALL) it has not read, oldest first, and marks them read for it.
--   Row level security on, service role only. No catalogue effect; consumer APIs untouched.
-- Replaces: nothing.
-- Retires: copying relay blocks between chats by hand.
-- No cron, job or setting. Nothing dropped or deleted.

create table pipeline.chat_relays (
  id bigint generated always as identity primary key,
  msg_id text not null unique check (length(btrim(msg_id)) between 1 and 80),
  from_code text not null check (length(btrim(from_code)) between 1 and 60),
  to_code text not null check (length(btrim(to_code)) between 1 and 300),
  re text check (re is null or length(re) <= 500),
  type text check (type is null or length(type) <= 60),
  body text not null check (length(body) between 1 and 200000),
  created_at timestamptz not null default now(),
  read_at timestamptz,
  read_by text
);
comment on table pipeline.chat_relays is 'CF-247 s1627: relays between Claude chats (Coordination, pilots, build chats): one row per message id, from, to (several comma-separated, or ALL), re, type, body, first read';
create index chat_relays_created on pipeline.chat_relays (created_at);
alter table pipeline.chat_relays enable row level security;
revoke all on pipeline.chat_relays from public, anon, authenticated;
grant select, insert, update on pipeline.chat_relays to service_role;

create table pipeline.chat_relay_reads (
  relay_id bigint not null references pipeline.chat_relays(id),
  reader_code text not null,
  read_at timestamptz not null default now(),
  primary key (relay_id, reader_code)
);
comment on table pipeline.chat_relay_reads is 'CF-247 s1627: each recipient chat''s own read of a relay, so a relay to several chats stays unread for each until it reads it';
alter table pipeline.chat_relay_reads enable row level security;
revoke all on pipeline.chat_relay_reads from public, anon, authenticated;
grant select, insert on pipeline.chat_relay_reads to service_role;

create function security.relay_post_v1(p_from text, p_to text, p_msg_id text, p_re text, p_type text, p_body text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare r pipeline.chat_relays%rowtype;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if coalesce(btrim(p_from), '') = '' or coalesce(btrim(p_to), '') = '' or coalesce(btrim(p_msg_id), '') = '' or coalesce(btrim(p_body), '') = '' then
    raise exception 'INVALID_INPUT: from, to, msg_id and body are required' using errcode = '22023';
  end if;
  insert into pipeline.chat_relays (msg_id, from_code, to_code, re, type, body)
  values (btrim(p_msg_id), btrim(p_from), btrim(p_to), nullif(btrim(p_re), ''), nullif(btrim(p_type), ''), p_body)
  on conflict (msg_id) do nothing
  returning * into r;
  if r.id is not null then return jsonb_build_object('ok', true, 'id', r.id, 'msg_id', r.msg_id, 'created_at', r.created_at); end if;
  -- the same message id again: the stored relay stands; say whether this body matches it
  select * into r from pipeline.chat_relays x where x.msg_id = btrim(p_msg_id);
  return jsonb_build_object('ok', true, 'id', r.id, 'msg_id', r.msg_id, 'created_at', r.created_at, 'duplicate', true, 'same_body', r.body = p_body);
end $function$;
comment on function security.relay_post_v1(text, text, text, text, text, text) is 'CF-247 s1627: post a relay once (msg_id unique); a repeat returns the stored relay and whether its body matches';
revoke all on function security.relay_post_v1(text, text, text, text, text, text) from public, anon, authenticated;
grant execute on function security.relay_post_v1(text, text, text, text, text, text) to service_role;

create function security.relay_inbox_v1(p_code text)
returns table (id bigint, msg_id text, from_code text, to_code text, re text, type text, body text, created_at timestamptz)
language plpgsql
security definer
set search_path to ''
as $function$
declare v_code text := btrim(coalesce(p_code, ''));
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if v_code = '' then raise exception 'INVALID_INPUT: a chat code is required' using errcode = '22023'; end if;
  return query
  with due as (
    select r.* from pipeline.chat_relays r
     where (exists (select 1 from unnest(string_to_array(r.to_code, ',')) t where lower(btrim(t)) in (lower(v_code), 'all')))
       and not exists (select 1 from pipeline.chat_relay_reads k where k.relay_id = r.id and k.reader_code = v_code)
     order by r.created_at, r.id
     for update of r
  ), marked as (
    insert into pipeline.chat_relay_reads (relay_id, reader_code) select d.id, v_code from due d on conflict do nothing returning relay_id
  ), first_read as (
    update pipeline.chat_relays r set read_at = now(), read_by = v_code where r.id in (select d.id from due d) and r.read_at is null returning r.id
  )
  -- the two writing parts (marked, first_read) run once whether or not they are read here
  select d.id, d.msg_id, d.from_code, d.to_code, d.re, d.type, d.body, d.created_at from due d
   order by d.created_at, d.id;
end $function$;
comment on function security.relay_inbox_v1(text) is 'CF-247 s1627: the relays addressed to a chat code (or ALL) that it has not read, oldest first; marks them read for that code';
revoke all on function security.relay_inbox_v1(text) from public, anon, authenticated;
grant execute on function security.relay_inbox_v1(text) to service_role;
