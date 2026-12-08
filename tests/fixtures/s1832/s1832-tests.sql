-- CF-247 s1832 executed cases. Runs only inside a rolled-back rehearsal after 20261213290400.
create temp table s1832_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare r jsonb; before int; after int;
begin
  select count(*) into before from pipeline.d74_field_batches where state = 'awaiting_readback';
  r := security.d74_validate_pending_v1('3ab98f80-6c9b-40da-a13f-b3f971683db5', 40);
  insert into s1832_t values (1, 'UOW batch 3ab98f80 (acknowledged before its check) is validated again and leaves awaiting_readback',
    (select state from pipeline.d74_field_batches where id = '3ab98f80-6c9b-40da-a13f-b3f971683db5') <> 'awaiting_readback', r);
  insert into s1832_t values (2, 'its receipts now carry a fresh validation',
    (select count(*) from pipeline.d74_row_dispositions d join lateral (select v.validated_at from pipeline.pilot_write_outcomes v where v.receipt_event_id = d.receipt_id order by v.id desc limit 1) o on true
      where d.batch_id = '3ab98f80-6c9b-40da-a13f-b3f971683db5' and o.validated_at > now() - interval '5 minutes') > 0,
    (select jsonb_object_agg(coalesce(o.state, 'none') || ':' || coalesce(o.reason, ''), 1) from pipeline.d74_row_dispositions d join lateral (select v.state, v.reason from pipeline.pilot_write_outcomes v where v.receipt_event_id = d.receipt_id order by v.id desc limit 1) o on true where d.batch_id = '3ab98f80-6c9b-40da-a13f-b3f971683db5'));
  perform security.d74_validate_pending_v1(b.id, 40) from pipeline.d74_field_batches b where b.state = 'awaiting_readback';
  select count(*) into after from pipeline.d74_field_batches where state = 'awaiting_readback';
  insert into s1832_t values (3, 'the other batches awaiting read-back move on too', after < before, jsonb_build_object('before', before, 'after', after));
end $t$;
