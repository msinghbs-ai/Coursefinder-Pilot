-- Forced-rollback cases only.
do $precision_cases$
declare baseline int:=security.website_baseline_rule_v1(); next_version int; learned numeric; start_date date:=date_trunc('week',now() at time zone 'Australia/Sydney')::date-14;
begin
 if security.website_rule_adopt_precision_v1(current_date)<>0 then raise exception 'Open week changed weights'; end if;
 insert into pipeline.website_weekly_precision(week_start,rule_version,signal,confirmed,contradicted,unresolved)
 values(start_date,baseline,'name',2,1,30),(start_date,baseline,'contact',0,0,60);
 if security.website_rule_adopt_precision_v1(start_date)<>0 then raise exception 'Unobserved cases or a small sample changed weights'; end if;
 update pipeline.website_weekly_precision set confirmed=10,contradicted=30 where rule_version=baseline and week_start=start_date and signal='name';
 next_version:=security.website_rule_adopt_precision_v1(start_date);
 if next_version=0 or next_version=baseline then raise exception 'Eligible poor precision missed'; end if;
 select (weights->>'name')::numeric into learned from pipeline.website_rule_versions where version=next_version;
 if learned is distinct from (select (weights->>'name')::numeric-1 from pipeline.website_rule_versions where version=baseline) then raise exception 'Weight moved by more than one'; end if;
 if not exists(select from pipeline.website_rule_adoptions where adopted_version=next_version and previous_version=baseline and changes->'name'->>'confirmed'='10') then raise exception 'Missing adoption provenance'; end if;
 if security.website_rule_adopt_precision_v1(start_date)<>0 then raise exception 'Duplicate adoption'; end if;
 if (select precision from pipeline.website_weekly_precision where week_start=start_date and rule_version=baseline and signal='contact') is not null then raise exception 'Unknown precision became zero'; end if;
 perform security.website_precision_tick_v1();
end $precision_cases$;
