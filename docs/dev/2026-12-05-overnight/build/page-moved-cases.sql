-- Disposable transactional rehearsal companion to the moved-page migration.
do $case$
declare t record;
begin
 for t in select * from (values
 ('https://example.edu/2026/course',true),
 ('https://example.edu/handbook?year=2026',true),
 ('https://example.edu/handbook?year=2027',false),
 ('https://example.edu/courses/2026018',false),
 ('https://example.edu/2026/course?year=2027',false),
 ('https://example.edu/courses/arts#2025',false)) v(url,expected)
 loop
  if security.page_moved_stale_edition_v1(t.url,2027) is distinct from t.expected then raise exception 'edition case %',t.url; end if;
 end loop;
end $case$;
