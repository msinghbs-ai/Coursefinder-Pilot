-- CF-247 s1606 (S1-Build, 4 Dec 2026; Platform Admin 4 Dec 16:46 (2), the P0 proof): description_summary_v1 jobs open.
--   s1605 widened the submit and (by paste file) the route check, but the job-open gate security.reader_job_open_v2 keeps its own route list,
--   so the first proof job (b4b31d37) was refused HELD:UNKNOWN_ROUTE before anything ran. This adds the route to that list, and records the
--   route's domain in the job manifest as descriptions (pipeline.reader_route_domains_v1), the same as description_v1.
--   Nothing else changes: the kill switch, job size, slots and cost estimate are the same; the route writes nothing.
-- Replaces: security.reader_job_open_v2 (md5 c022d1f0…) and pipeline.reader_route_domains_v1 (md5 31a34410…), in place: one exact replacement each, checked.
-- Retires: nothing.
-- No cron, job or switch. Nothing dropped or deleted. Consumer APIs untouched.

do $s1606$
declare d text; o text;
begin
  d := pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure);
  if md5(d) <> 'c022d1f04a098f5a13a821086fdc58e1' then raise exception 's1606 pre-check: security.reader_job_open_v2'; end if;
  o := $o$p_route not in ('pdf_tables', 'fields_v1', 'calendar_v1', 'crawl_page', 'reparse', 'entry_tables_v1', 'page_meta_v1', 'description_v1')$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1606: reader_job_open_v2 route list not found once'; end if;
  execute replace(d, o, $n$p_route not in ('pdf_tables', 'fields_v1', 'calendar_v1', 'crawl_page', 'reparse', 'entry_tables_v1', 'page_meta_v1', 'description_v1', 'description_summary_v1')$n$);

  d := pg_get_functiondef('pipeline.reader_route_domains_v1(text,text)'::regprocedure);
  if md5(d) <> '31a34410aa91f57d7dad34119ddf3b02' then raise exception 's1606 pre-check: pipeline.reader_route_domains_v1'; end if;
  o := $o$    when 'description_v1' then array['descriptions']$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1606: reader_route_domains_v1 line not found once'; end if;
  execute replace(d, o, $n$    when 'description_v1' then array['descriptions']
    when 'description_summary_v1' then array['descriptions']$n$);
end $s1606$;

do $chk$ begin
  if position('''description_summary_v1''' in pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure)) = 0 then
    raise exception 's1606: reader_job_open_v2 does not name the route';
  end if;
  if pipeline.reader_route_domains_v1('description_summary_v1', null) <> array['descriptions'] then
    raise exception 's1606: reader_route_domains_v1 does not map the route';
  end if;
end $chk$;
