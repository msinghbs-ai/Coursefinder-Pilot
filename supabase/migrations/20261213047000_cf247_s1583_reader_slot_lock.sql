-- CF-247 s1583 (S1-Build, 3 Dec 2026). Reader container jobs opened at the same moment no longer pick the same slot (DR-1 finding: of seven
-- qualification jobs submitted together, two picked reader-02; the gateway refused the second, 409 SLOT_BUSY, and the job failed).
-- Replaces: security.reader_job_open_v2 (one in-place addition: a transaction lock around the free-slot choice).
-- Retires: nothing.
-- No cron, job or switch. Nothing dropped or deleted.

do $pre$
begin
  if md5(pg_get_functiondef('security.reader_job_open_v2(uuid,text,int,text,text,text,text)'::regprocedure)) <> 'ffd7aad440d55bb5e15cad8ad8c4b75a' then
    raise exception 's1583 pre-check: reader_job_open_v2 is not the expected definition'; end if;
end $pre$;

do $edit$
declare d text := pg_get_functiondef('security.reader_job_open_v2(uuid,text,int,text,text,text,text)'::regprocedure);
  marker text := '    v_slots := greatest(1, least(security.pipeline_num_v1(''cloudflare_reader.slots'', 16)::int, 16));';
begin
  if position(marker in d) = 0 then raise exception 's1583: slot marker not found'; end if;
  execute replace(d, marker, '    perform pg_advisory_xact_lock(hashtext(''cf247 reader slot choice''));  -- s1583: one slot choice at a time (two jobs opened together took the same slot)' || chr(10) || marker);
end $edit$;

do $post$
begin
  if position('cf247 reader slot choice' in pg_get_functiondef('security.reader_job_open_v2(uuid,text,int,text,text,text,text)'::regprocedure)) = 0 then
    raise exception 's1583 post-check: the slot lock is missing'; end if;
end $post$;
