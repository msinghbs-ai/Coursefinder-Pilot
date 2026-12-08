-- CF-247 s1858 (S2-Dev-B, 8 Dec 2026; COORD-20261208-482 item 3, UTS and Adelaide calendars): security.calendar_decision_record_v1 (s1824) reads
--   the start of a period from its quote: the first date after a start word that follows the period label. Adelaide University's official calendar
--   prints a table whose date comes BEFORE its description ("Semester 1 / Date / Details / Mon 8 Feb / Orientation / Mon 22 Feb / Start of Teaching"),
--   so no date follows "Start of Teaching" and the recorder fell back to the first date after the label, the orientation day (8 Feb). Its 1,620
--   intake rows (199 courses) wait on RULE_B_APPROVED_CALENDAR_REQUIRED.
--   Now: when the quote has a start word but no date after it, the start is the last date between the label and the start word, provided only
--   line or table marks separate that date from the start word. Every other check is unchanged (the date given must equal the date read, the
--   quote must be printed on the stored page, a day is never inferred from a month). A quote with a date after its start word reads as before.
--   UTS needs no change: its official 2027 principal dates page proves Autumn Session 15 Feb and Spring Session 26 Jul with the recorder as it is
--   (rolled-back run, 8 Dec). Recording either calendar is a separate, approved step; this change records nothing.
-- Replaces: nothing.
-- Retires: nothing.
-- G1: no job. G2: no new value (the separators are a fixed reading pattern, marked). G3: no consumer object. Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $edit$
declare
  v_sig constant regprocedure := 'security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text)'::regprocedure;
  v_a constant text := $a$        if v_pos[v_k] > v_sw then v_best := v_hits[v_k]; exit; end if;
      end loop;
    end if;$a$;
  v_b constant text := $a$        if v_pos[v_k] > v_sw then v_best := v_hits[v_k]; exit; end if;
      end loop;
      -- s1858: a table that prints the date before its description ("mon 22 feb / start of teaching"): no date follows the start word, so the
      -- start is the last date between the label and the start word, when only line or table marks separate them
      if v_best is null then
        for v_k in reverse coalesce(array_length(v_pos, 1), 0) .. 1 loop
          if v_pos[v_k] > v_ppos and v_pos[v_k] < v_sw then
            if substr(v_nq, v_pos[v_k] + length(v_hits[v_k]), v_sw - v_pos[v_k] - length(v_hits[v_k])) ~ '^(\s|[/|:]|\\r|\\n|[-–—])*$' then  -- fixed: line and table marks
              v_best := v_hits[v_k];
            end if;
            exit;
          end if;
        end loop;
      end if;
    end if;$a$;
  v_def text;
begin
  if md5((select prosrc from pg_proc where oid = v_sig)) <> '5afd567d8d1e7619586f477ef49e066a' then
    raise exception 's1858: security.calendar_decision_record_v1 is not the body this change was written for';
  end if;
  v_def := pg_get_functiondef(v_sig);
  if (length(v_def) - length(replace(v_def, v_a, ''))) / length(v_a) <> 1 then raise exception 's1858: anchor not found exactly once'; end if;
  execute replace(v_def, v_a, v_b);
  if position('s1858: a table that prints the date before' in pg_get_functiondef(v_sig)) = 0 then raise exception 's1858: edit not applied'; end if;
end $edit$;
