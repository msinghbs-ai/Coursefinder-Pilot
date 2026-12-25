-- PROPOSED, not a migration (S1-Build-Tests to S1-Build, release 176; Untether-Equivalence, T19). S1-Build numbers and writes the migration.
-- Why: a page prints a fee or a start with no provable year. D74 says so (TARGET_YEAR_UNPROVED), and its row of pipeline.gap_reason_actions asks for one more
-- read, with no absence class. Once the page has been read on the intended build, security.gap_decide_v1 closes the pair but gives it no class, and the
-- controller records no absence: the gap has no reason, or keeps an older, wrong one.
-- What: when that read is already done, the pair closes as not_published_for_year, whose meaning is "its own page does not prove the year".
-- For S1-Build to settle: pairs already closed without a class are decided again only when an input changes.
do $patch$
declare
  v_def text := pg_get_functiondef('security.gap_decide_v1(uuid, text, integer, jsonb)'::regprocedure);
  v_at text := 'if v_action = ''queue_read'' and v_current then v_action := ''closed''; end if;';
begin
  if (length(v_def) - length(replace(v_def, v_at, ''))) / length(v_at) <> 1 then raise exception 'gap_decide_v1 is not the expected text'; end if;
  execute replace(v_def, v_at, 'if v_action = ''queue_read'' and v_current then v_action := ''closed''; v_class := coalesce(v_class, ''not_published_for_year''); end if;');
end $patch$;
