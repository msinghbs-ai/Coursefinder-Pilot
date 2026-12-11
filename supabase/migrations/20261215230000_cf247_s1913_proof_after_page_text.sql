-- CF-247 s1913: a stored D74 proof made before the page's latest page text reading is proved again (fix to s1897 and s1911).
-- Under the approvals by name of the Platform Admin, 11 Dec 2026 18:40 (PR 1: prove once) and 22:56 / 23:06 / 23:07 (read and judge every captured
-- page with no chat step). A reported fix (COORD-S1 11 Dec 23:32, Sydney QUOTE_NOT_ON_PAGE) that ships live at once. Generic engine work.
--
-- Measured 00:55 AEDT 12 Dec: after s1911 the 463 refused pages got their page text (00:36 to 00:41) and the existing quote re-check judged the first
-- rows again (batch ed34a538, 00:44), but they came back QUOTE_NOT_ON_PAGE although the quote is now printed in the page text: the re-check reused
-- the stored proof made at 17:10, before the page text existed, because a proof stays fresh for d74.proof_checkpoint_max_age_minutes (720) and its
-- key does not see the page text. Change: the claim and the ready check treat a proof as stale when an OK page text reading on the same bytes was
-- recorded after it, so the page is proved again with the text and the re-check judges it on the new proof. The proof key, the prover code and the
-- lifetime are unchanged (no re-proof wave: only pages whose page text is newer than their proof).
-- Replaces: a proof made before the page text counting as fresh
-- Retires: nothing
-- G1: no job. G2: no new value. G3: no consumer object. Nothing dropped or deleted.

create or replace function security.d74_page_text_at_v1(p_evidence uuid, p_sha text)
returns timestamptz
language sql
stable
security definer
set search_path = pg_catalog, public
as $function$
  -- CF-247 s1913: when the latest OK page text reading on these bytes was recorded (-infinity when none)
  select coalesce(max(r.recorded_at), '-infinity'::timestamptz) from pipeline.reader_job_results r
   where r.evidence_id = p_evidence and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from p_sha
$function$;
revoke all on function security.d74_page_text_at_v1(uuid, text) from public, anon, authenticated;

do $$
declare v_def text; v_n integer;
  a1 text := E'                          and c.proved_at >= v_fresh)';
  b1 text := E'                          and c.proved_at >= v_fresh and c.proved_at >= security.d74_page_text_at_v1(pg.evidence_id, pg.sha))  -- CF-247 s1913';
  a2 text := E'                          and c.proved_at >= k.fresh))';
  b2 text := E'                          and c.proved_at >= k.fresh and c.proved_at >= security.d74_page_text_at_v1(pg.evidence_id, pg.sha)))  -- CF-247 s1913';
begin
  if (select md5(prosrc) from pg_proc where proname = 'd74_proof_claim_v1' and pronamespace = 'security'::regnamespace) <> '2a15ef8585f7fc94b4451dc245f43138' then
    raise exception 's1913: security.d74_proof_claim_v1 is not the expected live body (CF-247 s1897)';
  end if;
  if (select md5(prosrc) from pg_proc where proname = 'd74_proof_ready_v1' and pronamespace = 'security'::regnamespace) <> 'dc8a33d3943b877037d65059cfbda564' then
    raise exception 's1913: security.d74_proof_ready_v1 is not the expected live body (CF-247 s1897)';
  end if;
  v_def := pg_get_functiondef((select oid from pg_proc where proname = 'd74_proof_claim_v1' and pronamespace = 'security'::regnamespace));
  v_n := (length(v_def) - length(replace(v_def, a1, ''))) / length(a1);
  if v_n <> 1 then raise exception 's1913: the claim freshness test is found % time(s)', v_n; end if;
  execute replace(v_def, a1, b1);
  v_def := pg_get_functiondef((select oid from pg_proc where proname = 'd74_proof_ready_v1' and pronamespace = 'security'::regnamespace));
  v_n := (length(v_def) - length(replace(v_def, a2, ''))) / length(a2);
  if v_n <> 1 then raise exception 's1913: the ready freshness test is found % time(s)', v_n; end if;
  execute replace(v_def, a2, b2);
  if position('CF-247 s1913' in (select prosrc from pg_proc where proname = 'd74_proof_claim_v1' and pronamespace = 'security'::regnamespace)) = 0
     or position('CF-247 s1913' in (select prosrc from pg_proc where proname = 'd74_proof_ready_v1' and pronamespace = 'security'::regnamespace)) = 0 then
    raise exception 's1913: an edit did not take';
  end if;
end
$$;
