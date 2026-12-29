#!/usr/bin/env bash
# CF-247 s2261: two sessions on an empty local PostgreSQL (never the Pilot). Usage: two-sessions.sh <file with the function body> ; needs a server on
# socket /tmp, port 5544. The stand-ins keep the live lock order: evaluate takes a key row, a cycle step takes the cycle row; the other session
# holds the cycle and then needs the key. Old body: deadlock detected, nothing stepped. New body: the free cycle is stepped, the held one next tick.
P="psql -h /tmp -p 5544 -U postgres -qAt -v ON_ERROR_STOP=0"
$P <<'S'
drop schema if exists security cascade; drop schema if exists pipeline cascade; drop schema if exists auth cascade;
create schema security; create schema pipeline; create schema auth;
create function auth.role() returns text language sql as $$ select 'service_role' $$;
create table pipeline.keys(id int primary key, n int default 0); insert into pipeline.keys values(1);
create table pipeline.mdg_cycles(id uuid primary key default gen_random_uuid(), state text, started_at timestamptz, stepped int default 0);
insert into pipeline.mdg_cycles(id,state,started_at) values('00000000-0000-0000-0000-00000000000a','admitted','2026-01-01'),('00000000-0000-0000-0000-00000000000b','admitted','2026-01-02'),('00000000-0000-0000-0000-00000000000c','held','2026-01-03');
create function security.pipeline_num_v1(text, numeric) returns numeric language sql as $$ select $2 $$;
-- stand-ins with the live lock order: evaluate locks a key row, step locks the cycle row
create function security.mdg_evaluate_v1(text,int) returns jsonb language plpgsql as $$ begin update pipeline.keys set n=n+1 where id=1; if $1='fees' then perform pg_sleep(1.5); end if; return '{}'; end $$;
create function security.mdg_cycle_step_v1(p uuid) returns jsonb language plpgsql as $$ begin perform 1 from pipeline.mdg_cycles where id=p for update; update pipeline.mdg_cycles set stepped=stepped+1 where id=p; return '{"bursts":1,"ended":false}'; end $$;
create function security.mdg_held_cycle_close_v1(uuid) returns jsonb language sql as $$ select '{}'::jsonb $$;
S
$P -f "$1"
( $P <<'S' 2>&1 | sed 's/^/  workflow: /'
begin; select 'holds cycle a' from pipeline.mdg_cycles where id='00000000-0000-0000-0000-00000000000a' for update; select pg_sleep(0.7); update pipeline.keys set n=n+100 where id=1; select 'got the key row'; commit;
S
) & sleep 0.3
$P -c "select jsonb_array_length(security.mdg_evaluate_tick_v1()->'cycles_stepped') || ' cycle(s) stepped'" 2>&1 | grep -E 'ERROR|stepped' | sed 's/^/  evaluate: /'
wait
$P -c "select 'after both: '||string_agg(right(id::text,1)||'='||stepped,' ' order by id) from pipeline.mdg_cycles"
$P -c "select 'next tick: '||(jsonb_array_length(security.mdg_evaluate_tick_v1()->'cycles_stepped'))||' stepped'"
