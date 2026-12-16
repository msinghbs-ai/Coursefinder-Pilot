-- CF-247 s1967 Engine-FirstYearFeeBasis: S2-Build-Reader's six cases (#3208, s1967-review-check.mjs md5 b80883a6497c17dd1e727bd8cb199128) against
-- the real bodies: the previous-year rule (security.course_previous_year_supersede_v1, s1764) never lets a first-year fee retire an annual one,
-- and Admin (security.course_fee_selected_v1) shows a first-year fee only when the course has no annual or indicative annual fee.
-- One existing course is borrowed; its fees are replaced inside the transaction. Triggers are off (replica role) so only these two functions act.
-- Rolled back; every row must say true.
begin;
set local session_replication_role = replica;
create temp table s1967_case(n int, label text, rows jsonb, want_active text, want_shown text) on commit drop;
insert into s1967_case values
 (1, 'annual 2026, then first-year 2027 arrives', '[[2026,45000,"annual"],[2027,30000,"first_year"]]', '2026 annual, 2027 first_year', '2026 annual'),
 (2, 'annual 2026, then annual 2027 arrives (control)', '[[2026,45000,"annual"],[2027,46000,"annual"]]', '2027 annual', '2027 annual'),
 (3, 'first-year 2026, then first-year 2027 (control)', '[[2026,29000,"first_year"],[2027,30000,"first_year"]]', '2027 first_year', '2027 first_year'),
 (4, 'indicative annual and first-year, both 2027', '[[2027,45000,"indicative_annual"],[2027,30000,"first_year"]]', '2027 first_year, 2027 indicative_annual', '2027 indicative_annual'),
 (5, 'first-year 2026, then annual 2027 arrives', '[[2026,30000,"first_year"],[2027,45000,"annual"]]', '2026 first_year, 2027 annual', '2027 annual'),
 (6, 'first-year 2027 only', '[[2027,30000,"first_year"]]', '2027 first_year', '2027 first_year');
create temp table s1967_out(n int, label text, active text, shown text, ok boolean) on commit drop;
do $t$
declare c uuid := (select id from catalogue.courses order by id limit 1); r record; x jsonb; a text; s jsonb;
begin
  if security.d74_reporting_year_v1() <> 2027 then raise exception 's1967 test: the cases assume reporting year 2027'; end if;
  for r in select * from s1967_case order by n loop
    delete from catalogue.course_fees where course_id = c;
    for x in select * from jsonb_array_elements(r.rows) loop
      insert into catalogue.course_fees(course_id, fee_year, amount, currency_code, basis, status, audience, fee_type)
      values (c, (x->>0)::int, (x->>1)::numeric, 'AUD', x->>2, 'active', 'international', 'provider_current_tuition');
      perform security.course_previous_year_supersede_v1(array[c]);
    end loop;
    select string_agg(fee_year || ' ' || basis, ', ' order by fee_year, basis) into a from catalogue.course_fees where course_id = c and status = 'active';
    s := security.course_fee_selected_v1(c, 'international', null) -> 'annual_tuition';
    insert into s1967_out values (r.n, r.label, a, coalesce((s->>'year') || ' ' || (s->>'basis'), 'none'),
      a = r.want_active and coalesce((s->>'year') || ' ' || (s->>'basis'), 'none') = r.want_shown);
  end loop;
end $t$;
select n, label, active, shown, ok from s1967_out order by n;
rollback;
