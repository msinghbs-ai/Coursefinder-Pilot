-- CF-247 v7.2 PR-D item D5 (approved by name by the Platform Admin, 9 Dec 2026 17:45 AEDT; Rule 0 item 2: reader rules are rows, set with
-- security.reader_rule_set_v1). One home for configuration in the new Admin: its Rules screen reads public.admin_reader_rules_v1 (live since
-- s1801) and edits a rule, for every university or for one, with a reason through this signed entry point. It only passes the call on to
-- security.reader_rule_set_v1, which keeps every check it has today (Platform Admin only, the rule key's allowed values, the audit row, the
-- Settings copy of a global value). A reason is required here too, so an empty one never reaches the audit row.
-- Guards: a new function only. G1: no job. G2: no operational value. G3: no consumer object. No spend. Nothing is dropped or deleted.
-- Replaces: nothing (a signed entry point for the existing security.reader_rule_set_v1)
-- Retires: nothing
create or replace function public.admin_reader_rule_set_v1(p_scope text, p_provider uuid, p_field text, p_key text, p_value jsonb, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- PR-D D5: the new Admin's Rules screen sets a reader rule (Platform Admin, with a reason); every check is security.reader_rule_set_v1's own
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule (Platform Admin)
    raise exception 'Platform Admin required' using errcode = '42501';
  end if;
  if nullif(btrim(coalesce(p_reason, '')), '') is null then
    raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023';
  end if;
  return security.reader_rule_set_v1(p_scope, p_provider, p_field, p_key, p_value, btrim(p_reason));
end
$function$;

comment on function public.admin_reader_rule_set_v1(text, uuid, text, text, jsonb, text) is 'PR-D D5 (9 Dec 2026): the new Admin Rules screen sets a reader rule through security.reader_rule_set_v1 (Platform Admin, with a reason).';
revoke all on function public.admin_reader_rule_set_v1(text, uuid, text, text, jsonb, text) from public, anon;
grant execute on function public.admin_reader_rule_set_v1(text, uuid, text, text, jsonb, text) to authenticated;
