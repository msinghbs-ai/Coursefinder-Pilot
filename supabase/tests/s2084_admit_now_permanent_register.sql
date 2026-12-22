-- CF-247 s2084 register correction, rolled back: after the migration, every Admit now register row is active under Tool-AdmitNow with no replacement,
-- and the GitHub request workflow row is retired. Ends with CF-DBTEST-PASSED.
do $t$
declare n_active int; n_tool int; v_gh text;
begin
  select count(*), count(*) filter (where status = 'active' and replaced_by is null) into n_tool, n_active from pipeline.component_register where introduced_in = 'Tool-AdmitNow';
  select status into v_gh from pipeline.component_register where introduced_in = 'Throwaway-GitHubRequestRoute';
  if n_tool = 0 or n_active <> n_tool then raise exception 'Admit now rows: % of % active', n_active, n_tool; end if;
  if v_gh is distinct from 'retired' then raise exception 'GitHub request workflow row: %', v_gh; end if;
  raise exception 'CF-DBTEST-PASSED s2084: % Admit now rows active, GitHub request workflow retired', n_tool;
end $t$;
