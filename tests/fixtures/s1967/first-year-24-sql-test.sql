-- CF-247 s1967 Engine-FirstYearFeeBasis: Programme Control's 24 first-year cases (#3177, PC-V74-FIRST-YEAR-24.csv) against the SQL proof
-- (security.d74_fee_other_period_v1 and security.d74_fee_period_proved_v1), the twin of the TS proof. One stand-in university per case carries the
-- case's conflicting fees.period_patterns; the platform row carries the corrected list (step 7). Rolled back; every row must say true.
begin;
update pipeline.reader_rules set state = 'retired', retired_at = now() where scope = 'global' and field = 'fees' and rule_key = 'period_patterns' and state = 'active';
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason) values ('global', null, 'fees', 'period_patterns', '["first_year=first[- ]year|1st[- ]year|year 1", "annual=annual|per year"]'::jsonb, 'active', 's1967 test');
with c(n, prov, line, period, uni, expected) as (values
  (1, 'bcdef27d-9452-51c6-9e70-a3ac6dd8c9bd'::uuid, '2027 indicative first-year tuition fee A$30,000', 'annual', '["annual=first[- ]year|annual", "first_year=year 1"]'::jsonb, false),
  (2, '5847a454-a6c1-5c4c-9f88-f7bd80edb703'::uuid, '2027 year 1 tuition fee A$30,000', 'year', '["annual=year 1|annual", "first_year=first[- ]year"]'::jsonb, false),
  (3, 'a0d4fa07-bff8-5b35-b2d0-dbd9a9b1a9ba'::uuid, '2027 1st year tuition fee A$30,000', 'annual', '["annual=1st year|annual", "first_year=first[- ]year"]'::jsonb, false),
  (4, 'b996fc26-545a-500c-b817-17752bc0a968'::uuid, '2027 first-year tuition fee A$30,000', 'annual', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, false),
  (5, '770a8778-ef93-562c-8a53-2b0909d01ae1'::uuid, '2027 first-year tuition fee A$30,000', 'year', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, false),
  (6, '24ac8c70-b2df-5ba5-b16b-44f5b63c373b'::uuid, '2027 first-year tuition fee A$30,000', 'first_year', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, true),
  (7, 'c76f2732-a488-5364-8397-d5387a0525bf'::uuid, '2027 first year tuition fee A$30,000', 'annual', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, false),
  (8, '2a9d8620-8ee1-50e2-96d9-75c5ff8d893e'::uuid, '2027 first year tuition fee A$30,000', 'year', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, false),
  (9, 'cacbdf24-404a-524a-8a39-518dfd75821f'::uuid, '2027 first year tuition fee A$30,000', 'first_year', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, true),
  (10, '27e1315f-c561-5120-87b2-df3696fe5dd5'::uuid, '2027 1st year tuition fee A$30,000', 'annual', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, false),
  (11, '5af07ebf-c7b6-5865-9b28-76086e335be6'::uuid, '2027 1st year tuition fee A$30,000', 'year', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, false),
  (12, '802d5198-3b17-57b6-9ea8-a233627af00c'::uuid, '2027 1st year tuition fee A$30,000', 'first_year', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, true),
  (13, '7cf9ebbd-f261-5d27-b0a4-055c763c3794'::uuid, '2027 1st-year tuition fee A$30,000', 'annual', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, false),
  (14, '39821bc2-3760-514f-9796-bca3a4cb7679'::uuid, '2027 1st-year tuition fee A$30,000', 'year', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, false),
  (15, '425ac3bf-82d5-57ef-b4ce-194f110d2d01'::uuid, '2027 1st-year tuition fee A$30,000', 'first_year', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, true),
  (16, '46d4474a-8183-5a87-a825-dccb22d8c5ac'::uuid, '2027 year 1 tuition fee A$30,000', 'annual', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, false),
  (17, '3245cce8-3ea6-53b2-bb96-2cad87f94012'::uuid, '2027 year 1 tuition fee A$30,000', 'year', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, false),
  (18, '298105ef-0228-5cb7-9276-adc52fd93591'::uuid, '2027 year 1 tuition fee A$30,000', 'first_year', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, true),
  (19, '07cf193f-5ad7-5177-806a-60a871288df7'::uuid, '2027 annual tuition fee A$30,000', 'annual', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, true),
  (20, 'a4581641-d1d1-5b45-8077-de48acaf020b'::uuid, '2027 annual tuition fee A$30,000', 'year', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, true),
  (21, '9df41708-79e0-5fe0-98d2-8ca8da484d12'::uuid, '2027 annual tuition fee A$30,000', 'first_year', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, false),
  (22, 'ab6ded94-6b7c-57dc-b8e7-b3c7682e3062'::uuid, '2027 per year tuition fee A$30,000', 'annual', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, true),
  (23, '761733d1-96aa-587a-844d-1344ee99d3fc'::uuid, '2027 per year tuition fee A$30,000', 'year', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, true),
  (24, '75532989-b0ee-5dcb-9d80-1b32446565e2'::uuid, '2027 per year tuition fee A$30,000', 'first_year', '["annual=first[- ]year|1st[- ]year|year 1|annual|per year", "first_year=year one"]'::jsonb, false)),
ins as (insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason)
  select 'provider', c.prov, 'fees', 'period_patterns', c.uni, 'active', 's1967 test' from c returning provider_id)
select count(*) from ins;
with c(n, prov, line, period, expected) as (select n, prov, line, period, expected from (values
  (1, 'bcdef27d-9452-51c6-9e70-a3ac6dd8c9bd'::uuid, '2027 indicative first-year tuition fee A$30,000', 'annual', false),
  (2, '5847a454-a6c1-5c4c-9f88-f7bd80edb703'::uuid, '2027 year 1 tuition fee A$30,000', 'year', false),
  (3, 'a0d4fa07-bff8-5b35-b2d0-dbd9a9b1a9ba'::uuid, '2027 1st year tuition fee A$30,000', 'annual', false),
  (4, 'b996fc26-545a-500c-b817-17752bc0a968'::uuid, '2027 first-year tuition fee A$30,000', 'annual', false),
  (5, '770a8778-ef93-562c-8a53-2b0909d01ae1'::uuid, '2027 first-year tuition fee A$30,000', 'year', false),
  (6, '24ac8c70-b2df-5ba5-b16b-44f5b63c373b'::uuid, '2027 first-year tuition fee A$30,000', 'first_year', true),
  (7, 'c76f2732-a488-5364-8397-d5387a0525bf'::uuid, '2027 first year tuition fee A$30,000', 'annual', false),
  (8, '2a9d8620-8ee1-50e2-96d9-75c5ff8d893e'::uuid, '2027 first year tuition fee A$30,000', 'year', false),
  (9, 'cacbdf24-404a-524a-8a39-518dfd75821f'::uuid, '2027 first year tuition fee A$30,000', 'first_year', true),
  (10, '27e1315f-c561-5120-87b2-df3696fe5dd5'::uuid, '2027 1st year tuition fee A$30,000', 'annual', false),
  (11, '5af07ebf-c7b6-5865-9b28-76086e335be6'::uuid, '2027 1st year tuition fee A$30,000', 'year', false),
  (12, '802d5198-3b17-57b6-9ea8-a233627af00c'::uuid, '2027 1st year tuition fee A$30,000', 'first_year', true),
  (13, '7cf9ebbd-f261-5d27-b0a4-055c763c3794'::uuid, '2027 1st-year tuition fee A$30,000', 'annual', false),
  (14, '39821bc2-3760-514f-9796-bca3a4cb7679'::uuid, '2027 1st-year tuition fee A$30,000', 'year', false),
  (15, '425ac3bf-82d5-57ef-b4ce-194f110d2d01'::uuid, '2027 1st-year tuition fee A$30,000', 'first_year', true),
  (16, '46d4474a-8183-5a87-a825-dccb22d8c5ac'::uuid, '2027 year 1 tuition fee A$30,000', 'annual', false),
  (17, '3245cce8-3ea6-53b2-bb96-2cad87f94012'::uuid, '2027 year 1 tuition fee A$30,000', 'year', false),
  (18, '298105ef-0228-5cb7-9276-adc52fd93591'::uuid, '2027 year 1 tuition fee A$30,000', 'first_year', true),
  (19, '07cf193f-5ad7-5177-806a-60a871288df7'::uuid, '2027 annual tuition fee A$30,000', 'annual', true),
  (20, 'a4581641-d1d1-5b45-8077-de48acaf020b'::uuid, '2027 annual tuition fee A$30,000', 'year', true),
  (21, '9df41708-79e0-5fe0-98d2-8ca8da484d12'::uuid, '2027 annual tuition fee A$30,000', 'first_year', false),
  (22, 'ab6ded94-6b7c-57dc-b8e7-b3c7682e3062'::uuid, '2027 per year tuition fee A$30,000', 'annual', true),
  (23, '761733d1-96aa-587a-844d-1344ee99d3fc'::uuid, '2027 per year tuition fee A$30,000', 'year', true),
  (24, '75532989-b0ee-5dcb-9d80-1b32446565e2'::uuid, '2027 per year tuition fee A$30,000', 'first_year', false)) v(n, prov, line, period, expected)),
o as (select c.*, case when security.fee_basis_family_v1(c.period) is not distinct from 'annual'
     then not security.d74_fee_other_period_v1(c.prov, c.line, null)
          and c.line ~* ('\m(' || (select string_agg(substr(e, strpos(e, '=') + 1), '|') from (
                 select jsonb_array_elements_text(security.reader_rule_v1(c.prov, 'fees', 'period_patterns', null)) e
                 union select jsonb_array_elements_text(security.reader_rule_v1(null, 'fees', 'period_patterns', null)) e) u
               where lower(btrim(left(e, strpos(e, '=') - 1))) = 'annual') || ')\M')
     else security.d74_fee_period_proved_v1(c.prov, c.period, c.line, null) end direct from c)
select n, period, direct, expected, direct = expected ok from o order by n;
rollback;
