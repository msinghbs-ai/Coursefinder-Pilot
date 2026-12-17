-- Guards: CF-247 s1982 (COORD-S1 #3410 option 2): the fees equality rule, on the Monash regression shape and its neighbours. Pure: evaluates the
-- migration's row rule on literal rows in one rolled-back transaction. Prints PASS/FAIL lines.
begin;
do $t$
declare r record; ok boolean; rule text;
begin
  for r in select * from (values
    (1, 'QUOTE_NOT_ON_PAGE', 'FIELD_ALREADY_FILLED', 'c1', 'c1', 52240, 52240, true,  'both_refuse'),   -- the Monash 8992504a shape
    (2, 'ROW_VERIFIED',      'FIELD_ALREADY_FILLED', 'c1', 'c1', 52240, 52240, false, null),            -- one admits, one refuses: shut
    (3, 'ROW_VERIFIED',      'ROW_VERIFIED',         'c1', 'c1', 52240, 47440, false, null),            -- admitted values differ: shut
    (4, 'QUOTE_NOT_ON_PAGE', 'FIELD_ALREADY_FILLED', 'c1', 'c2', 52240, 52240, false, null),            -- refusals of different courses: shut
    (5, 'ROW_SUPERSEDES',    'QUOTE_NOT_ON_PAGE',    'c1', 'c1', 52240, 52240, false, null),            -- a supersede against a refusal: shut
    (6, 'ROW_VERIFIED',      'ROW_VERIFIED',         'c1', 'c1', 52240, 52240, true,  'same_outcome'),
    (7, null,                'FIELD_ALREADY_FILLED', null, 'c1', null, 52240, false, null)              -- a row on one side only: shut
  ) v(n, a, b, ca, cb, xa, xb, want, want_rule) loop
    ok := (r.a is not distinct from r.b and r.ca is not distinct from r.cb and r.xa is not distinct from r.xb)
          or (r.a is not null and r.b is not null and r.a not in ('ROW_VERIFIED', 'ROW_SUPERSEDES') and r.b not in ('ROW_VERIFIED', 'ROW_SUPERSEDES') and r.ca is not distinct from r.cb);
    rule := case when r.a is not distinct from r.b and r.ca is not distinct from r.cb and r.xa is not distinct from r.xb then 'same_outcome'
                 when r.a is not null and r.b is not null and r.a not in ('ROW_VERIFIED', 'ROW_SUPERSEDES') and r.b not in ('ROW_VERIFIED', 'ROW_SUPERSEDES') and r.ca is not distinct from r.cb then 'both_refuse' end;
    if ok = r.want and rule is not distinct from r.want_rule then raise notice 'PASS %', r.n; else raise notice 'FAIL % (% %)', r.n, ok, rule; end if;
  end loop;
end $t$;
rollback;
