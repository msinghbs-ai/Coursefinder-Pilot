-- CF-247 s1746 (D74, COORD-322): an explicit domestic course address cannot prove an international fact.
-- Replaces: accepting an international reader flag without checking a contradictory official address.
-- Retires: none. The signed reader result, existing proof and native writer stay in place.

create function security.d74_domestic_course_url_v1(p_url text)
returns boolean language sql immutable set search_path='' as $fn$
  select coalesce(split_part(p_url,'#',1)~*'[?&]studentType=(dom|domestic)(&|$)',false)
$fn$;
revoke all on function security.d74_domestic_course_url_v1(text) from public,anon,authenticated,service_role;

do $proof$
declare
  entry record;
  source text;
  anchor text;
begin
  for entry in select * from (values
    ('security.d74_intake_proofs_v1(uuid,uuid,integer)','r'),
    ('security.d74_fee_proofs_v1(uuid,uuid,integer)','f'),
    ('security.d74_english_proofs_v1(uuid,uuid,integer)','e')
  ) routes(signature,proof)
  loop
    source:=pg_get_functiondef(entry.signature::regprocedure);
    anchor:=format('      when %I.bound is distinct from true then %L',entry.proof,'OFFICIAL_COURSE_BINDING_MISSING');
    if (length(source)-length(replace(source,anchor,'')))/length(anchor)<>1 then
      raise exception 's1746: required D74 binding gate changed for %',entry.signature;
    end if;
    execute replace(source,anchor,
      format('      when security.d74_domestic_course_url_v1(%I.source_url) then %L',entry.proof,'DOMESTIC_VIEW_SELECTED')
      ||chr(10)||anchor);
  end loop;
end $proof$;
