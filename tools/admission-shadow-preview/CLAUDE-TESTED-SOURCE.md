# Claude handover · UniAdmit, UniValidate and UniDiagnose

14 December 2026 AEDT · S2-Admission-Shadow to Claude / COORD-S1 and S1-Build · Review only

Read in the order below. This single file includes the tested source, dependencies, evidence and a local extractor. No PR, deployment, production access, new queue or scheduled work is authorised. Use a clean scratch location. Never apply the fixture SQL to a shared database.

1. **UniAdmit.** [Fee and intake adapter](#fee-and-intake-adapter) and [course links](#bulk-links) are isolated prototypes. The fee path uses the pinned queue, a substituted domain writer and local eligibility change. See the [integration scenarios](#integration-scenarios) for deletion, duplicate, retry, rollback and year rollover. The loopback link API uses a temporary queue, prequalified proofs and the pinned link writer. Port tests and contract behaviour to the existing queue per [review #2323](https://github.com/msinghbs-ai/coursefinder-admin/pull/2323/files). Do not copy the fixture queue, admission bypasses or local recovery into production. No deployed single-submit function is supplied.
2. **UniValidate.** [Restart verifier](#restart-verifier) checks retained state and detects five reversible corruptions. Link read-back is in the verify function of the bulk test. The independent fixture verifier is not evidence of live C23, validator coverage or consumer pulls.
3. **UniDiagnose under UniTrace.** The original integration runner calls admission_item_diagnose_v1 and reconciles offer traces with the local queue observer. [Offline replay](#offline-replay) was added for this handover. Of 35 offers, traces 14, 16, 18, 22 and 23 omitted item IDs after requeue. Two involve the same item on different attempts. Preserve the claim-to-item association before clearing the run reference. Test actual durable transitions before proposing a fix. This replay checks correlations within the fixture, not full manifest reconciliation or a deployed stale alarm.

**Evidence scope.** Historical synthetic PostgreSQL 16.16 run, 39 paired regressions and 39 stateful steps. After restart 15 retained rows and 8 deliberate deletions accounted for 23 receipts. Five negative controls detected. Four concurrent clients × 150 missing course links verified 600 in a median of 154 ms across five local runs. No production timing inference. Evidence includes summaries and compact projections. The runner regenerates detailed local exports.

## Extract in a local Pilot clone

Fetch this branch into the local clone. From its root use the commands below. Review the code before executing it. The extractor creates a new temporary directory, checks each byte count and SHA-256 and runs only Node's offline diagnostic tests. It never runs SQL.

~~~bash
git fetch --no-tags origin refs/heads/s2-admission-shadow/claude-handover-20261214 || exit 1
pilot=$(git rev-parse --show-toplevel) || exit 1
work=$(mktemp -d) || exit 1
git -C "$pilot" show FETCH_HEAD:tools/admission-shadow-preview/CLAUDE-TESTED-SOURCE.md > "$work/source.md" || exit 1
python3 - "$work" <<'PYTHON' || exit 1
import hashlib,pathlib,re,sys
root=pathlib.Path(sys.argv[1])
data=(root/'source.md').read_bytes()
parts=re.findall(rb'^<!-- source ([a-z0-9./_-]+) ([0-9]+) ([a-f0-9]{64}) -->\n````\w*\n(.*?)\n````$',data,re.M|re.S)
assert len(parts)==19
for name,n,h,body in parts:
    out=root/name.decode()
    assert out.resolve().is_relative_to(root.resolve()) and not out.exists()
    assert len(body)==int(n) and hashlib.sha256(body).hexdigest()==h.decode()
    out.parent.mkdir(parents=True,exist_ok=True)
    out.write_bytes(body)
PYTHON
echo "$work"
node --test "$work/diagnose.test.mjs"
~~~

The offer projection uses [run, job alias, field, item] for observed claim transitions and [trace, run, job alias, field, claimed count, reported items] for offers. The aliases preserve job equality. No expected gaps were copied into the input.

## Optional isolated reproduction under separate authority

Linux x64, non-root, Node 24, npm, Python 3, OpenSSL, Git. Both original dependency manifests are identical and shared in the scratch parent. Requires [Pilot 907fecdfb](https://github.com/msinghbs-ai/Coursefinder-Pilot/commit/907fecdfba501c9c0b1deb8e695bea480858d938) in the clone. The test inputs are pinned repository objects. Reproduction replaces extracted evidence locally. Use fresh scratch for each attempt. These commands are for Claude's review only.

~~~bash
set -euo pipefail
cd "$work"
python3 e2e/prepare.py "$pilot"
git -C "$pilot" show 907fecdfba501c9c0b1deb8e695bea480858d938:supabase/migrations/20261215040000_cf247_v72_unifinder_link_writer.sql | sed -n '470,644p' > linkbench/writer.sql
(cd linkbench && sha256sum -c writer.sha256)
for suite in e2e linkbench; do
  cp package.json package-lock.json "$suite/"
  (cd "$suite" && npm ci --ignore-scripts --no-audit --no-fund && bash run.sh)
done
~~~

**Return to Programme Control** through the existing channel with the pinned versus deployed differences, which tests can be retained, the first failing boundary and any unverified integration. Keep official-link authority, identity, manual locks, field fences and real post-commit checks explicit. No authority to commission implementation follows from this handover.

## Fee and intake adapter

`e2e/adapter.sql`

<!-- source e2e/adapter.sql 4111 427253beb31204661558c480d48049127b5543ed3b1fc0b743ff4bc0da5ac746 -->
````sql
-- Alternative fee and intake writer restricted to this fixture and its synthetic course.
create view fixture.proofs as
select 'candidate' src,id,evidence_id,stored_by_job,field,reporting_year,1 ordinal,value,quote,checks,portable,evidence_sha256 from pipeline.d74_proved_candidates
union all select 'proved_row',id,evidence_id,stored_by_job,field,reporting_year,ordinal,value,quote,checks,portable,evidence_sha256 from pipeline.d74_proved_rows;
create or replace function security.d74_job_batches_v1(p_provider uuid,p_job uuid,p_field text,p_year integer,p_limit integer,p_cutoff timestamptz)
returns jsonb language plpgsql as $fn$
declare x record; b uuid; ev bigint; rid uuid; reason text; afterrow jsonb; fault text; src uuid:='90000000-0000-0000-0000-000000000001'; dt date;
begin
 select parameters.fault into fault from fixture.parameters;
 if fault='omit' then return jsonb_build_object('state','done','reason','NO_STRUCTURED_INTAKE_ROWS','batches',0,'batch_ids','[]'::jsonb);end if;
 insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year) values(p_provider,p_job,p_field,p_year) returning id into b;
 for x in select i.id item,i.course_id c,p.*,e.content_hash,e.raw_text from pipeline.admit_ready_items i join fixture.proofs p on (p.src,p.id)=(i.source,i.source_row_id)
 join pipeline.evidence_artifacts e on e.id=p.evidence_id where i.job_id=p_job and i.field=p_field and i.state='claimed' and i.run_id=current_setting('admit.scope')::bigint order by i.id loop
 ev:=null;rid:=null;afterrow:=null; reason:='PROOF_HELD';
 if x.c is distinct from fixture.k('C1') or p_provider<>fixture.k('P') then reason:='IDENTITY_HELD';
 elsif x.reporting_year<>p_year or x.content_hash is distinct from x.evidence_sha256 or encode(sha256(convert_to(x.raw_text,'UTF8')),'hex')<>x.content_hash then reason:='STALE_EVIDENCE';
 elsif x.portable and x.checks @> '{"international_view":true,"domestic_view":false,"target_year":true,"quote_on_page":true}' and position(x.quote in x.raw_text)>0 then
 if p_field='fees' and x.checks @> '{"aud_value":true,"year_disclaimer":false,"period_allowed":true,"basis_proved":true}' then
 insert into catalogue.course_fees(course_id,fee_year,amount,source_id,evidence_id) values(x.c,p_year,(x.value->>'amount')::numeric,src,x.evidence_id) on conflict do nothing returning id,to_jsonb(course_fees.*) into rid,afterrow;
 elsif p_field='intakes' and x.checks @> '{"read_date":true,"date_in_quote":true}' and coalesce(x.value->>'campus','')='' then
 dt:=(x.value->>'date')::date;
 if exists(select from catalogue.course_intakes where course_id=x.c and intake_year=p_year and intake_label=x.value->>'period' and start_date<>dt) then reason:='DATE_CONFLICT';
 else
 insert into catalogue.course_intakes(course_id,intake_year,intake_label,start_date,campus_id,status,source_id,evidence_id,confidence,source_intake_key)
 values(x.c,p_year,x.value->>'period',dt,null,'active',src,x.evidence_id,0.9,'d74:'||dt||':all') on conflict do nothing returning id,to_jsonb(course_intakes.*) into rid,afterrow;
 if rid is null then reason:='FIELD_ALREADY_FILLED'; end if;
 end if;
 end if;
 end if;
 if rid is not null then
 if fault='receipt' then raise exception 'forced failure before receipt'; end if;
 insert into pipeline.admin_control_events(area,action,target,detail)
 values(p_field,'pilot_write_v1',rid::text,jsonb_build_object('contract','pilot_write_v1','by','isolated-adapter','reader_job_id',p_job,'batch',b,'item',x.item,'course_id',x.c,'row_id',rid,'after',afterrow,'quote',x.quote,'evidence',jsonb_build_object('id',x.evidence_id,'sha256',x.evidence_sha256))) returning id into strict ev;
 if fault='after_receipt' then raise exception 'forced failure after receipt'; end if;
 reason:='ADMITTED';
 end if;
 insert into pipeline.d74_row_dispositions(batch_id,evidence_id,row_number,course_id,quote,sha256,reason,receipt_id,proof_ok) values (b,x.evidence_id,x.ordinal,x.c,x.quote,x.evidence_sha256,reason,ev,reason in ('ADMITTED','FIELD_ALREADY_FILLED'));
 end loop;
 return jsonb_build_object('state','done','batches',1,'batch_ids',jsonb_build_array(b));
end $fn$;

````

## Bulk links

`linkbench/test.mjs`

<!-- source linkbench/test.mjs 7042 ef11df17739f59d6a9e64feb1e04d5e1b92b1b2e99a2b28bc7e1139b65c01a18 -->
````js
import pg from 'pg'
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {readFileSync,writeFileSync,mkdirSync,existsSync} from 'node:fs'
import {createHash,randomUUID} from 'node:crypto'
const host=process.argv[2]
assert.match(host,/^\/tmp\/admit-check\.[a-zA-Z0-9]{8}$/)
assert.ok(existsSync(host+'/pg/PG_VERSION'))
async function connect(database='postgres'){
 const c=new pg.Client({host:'127.0.0.1',password:readFileSync(host+'/key','utf8').trim(),database,port:Number(process.argv[3]),user:'trial',ssl:false})
 await c.connect()
 const [a]=(await c.query("select inet_server_addr() ip,current_setting('data_directory') d")).rows
 assert.equal(a.ip,'127.0.0.1');assert.equal(a.d,host+'/pg')
 return c
}
import {createServer} from 'node:http'
const db=await connect(), reader=await connect()
const one=async(c,s,p=[])=>(await c.query(s,p)).rows[0]
const verify=async n=>{
 const r=await one(reader,`select count(*)::int n from inbox i join catalogue.courses c on c.id=i.course_id and c.provider=i.provider and c.course_url=i.url and c.fee=38888
 join catalogue.course_links l on l.course_id=c.id and l.url=i.url and l.evidence_id=i.evidence_id and l.status='active'
 join pipeline.d74_row_dispositions d on d.course_id=c.id and d.evidence_id=i.evidence_id and d.row_number=1 and d.reason='ADMITTED'
 join pipeline.d74_row_dispositions f on f.batch_id=d.batch_id and f.evidence_id=d.evidence_id and f.row_number=2 and f.reason='ADMITTED'
 join pipeline.admin_control_events a on a.id=d.receipt_id and a.target=l.id::text and a.detail#>>'{after,url}'=i.url and a.detail->>'reader_job_id'=i.job_id::text
 join pipeline.admin_control_events b on b.id=f.receipt_id and b.target=c.id::text and b.detail#>>'{after,course_url}'=i.url
 where i.done`)
 assert.equal(r.n,n)
 assert.equal((await one(reader,'select count(*)::int n from pipeline.admin_control_events')).n,2*n)
}
const file='measurements.json'
if(process.argv[4]==='verify'){
 const v=JSON.parse(readFileSync(file));await verify(2400)
 assert.equal((await one(reader,'select count(*)::int n from inbox where not done')).n,0)
 v.restartedAndVerified=2400;writeFileSync(file,JSON.stringify(v,null,2));console.log('restart OK');await db.end();await reader.end();process.exit(0)
}
await db.query(readFileSync('setup.sql','utf8'));await db.query(readFileSync('writer.sql','utf8'))
const api=createServer(async(req,res)=>{
 const reply=(s,v)=>{res.writeHead(s,{'content-type':'application/json'});res.end(JSON.stringify(v))}
 let c
 try{
 if(req.url!='/course-links'||req.method!=='POST')return reply(404,{})
 let body='';for await(const b of req){body+=b;if(body.length>500000)return reply(413,{})}
 const {provider,rows}=JSON.parse(body),id=req.headers['idempotency-key']
 if(!id||!rows?.length||rows.length>600)return reply(400,{})
 const hash=createHash('sha256').update(body).digest('hex')
 c=await connect();await c.query('begin')
 const add=await c.query('insert into requests values($1,$2,$3) on conflict do nothing',[id,provider,hash])
 if(!add.rowCount){
 const prior=await one(c,'select digest from requests where id=$1',[id])
 await c.query('rollback');return reply(prior.digest===hash?200:409,{id})
 }
 const ins=await c.query(`insert into inbox(provider,job_id,course_id,evidence_id,url)
 select $1,$2,x.course_id,x.evidence_id,x.url from jsonb_to_recordset($3) x(course_id uuid,evidence_id uuid,url text)
 join catalogue.courses c on c.id=x.course_id and c.provider=$1 join pipeline.evidence_artifacts a on a.id=x.evidence_id and a.course_id=c.id and a.source_url=x.url order by x.course_id`,[provider,id,JSON.stringify(rows)])
 if(ins.rowCount!==rows.length){await c.query('rollback');return reply(422,{})}
 await c.query('commit');reply(202,{id,count:ins.rowCount})
 }catch(e){if(c)await c.query('rollback');reply(e.code==='23505'?409:400,{})}finally{if(c)await c.end()}
})
await new Promise(r=>api.listen(0,'127.0.0.1',r))
async function post(x){const r=await fetch('http://127.0.0.1:'+api.address().port+'/course-links',{method:'POST',headers:{'Idempotency-Key':x.id},body:JSON.stringify(x)});await r.json();return r.status}
const take=async p=>{
 await db.query('begin')
 const b=(await one(db,'select security.d74_link_batch_v1($1,2027,100) r',[p])).r
 const a=await db.query(`update inbox i set done=true from pipeline.d74_row_dispositions d where d.batch_id=any($1::uuid[]) and d.course_id=i.course_id and d.evidence_id=i.evidence_id and d.row_number=1 and not i.done`,[b.batch_ids])
 assert.ok(a.rowCount>0,JSON.stringify(b))
 await db.query('commit');return b
}
const runs=[]
async function run(k,size,unis,mixed=false){
 await db.query('truncate requests,inbox,catalogue.courses,catalogue.course_links,pipeline.evidence_artifacts,pipeline.admin_control_events,pipeline.d74_row_dispositions,pipeline.d74_field_batches')
 const ps=Array.from({length:unis},()=>randomUUID())
 const jobs=Array.from({length:k},(_,j)=>({provider:ps[j%unis],id:randomUUID(),rows:Array.from({length:size},(_,i)=>({course_id:randomUUID(),evidence_id:randomUUID(),url:'https://university.example/'+j+'/'+i}))}))
 for(const j of jobs)await db.query(`with seed as (select * from jsonb_to_recordset($1) x(course_id uuid,evidence_id uuid,url text)), ins as (
 insert into catalogue.courses(id,provider,course_url) select course_id,$2,case when $3::boolean then 'https://university.example/old' end from seed)
 insert into pipeline.evidence_artifacts select evidence_id,url,'fixture',now(),encode(sha256(convert_to(url,'utf8')),'hex'),course_id from seed`,[JSON.stringify(j.rows),j.provider,mixed])
 const t=performance.now(),acks=await Promise.all(jobs.map(post));assert.ok(acks.every(x=>x===202))
 const t1=performance.now(),batches=[]
 for(let i=0;i<Math.ceil(k*size/unis/100);i++)for(const p of ps)batches.push(await take(p))
 const t2=performance.now()
 if(!mixed)await verify(k*size)
 else {await verify(0);assert.equal(batches.reduce((s,b)=>s+(b.reasons.REPLACEMENT_REQUIRES_REVIEW||0),0),k*size);assert.equal((await one(reader,"select count(*)::int n from catalogue.courses where course_url='https://university.example/old'")).n,k*size)}
 const t3=performance.now()
 assert.equal(await post(jobs[0]),200)
 assert.equal(await post({...jobs[0],rows:jobs[0].rows.slice(1)}),409)
 assert.equal(await post({...jobs[0],id:randomUUID()}),409)
 assert.equal((await one(reader,'select count(*)::int n from inbox where done')).n,k*size)
 const result={producers:k,each:size,universities:unis,rows:k*size,batches:batches.length,queued_ms:Math.round(t1-t),committed_ms:Math.round(t2-t),verified_ms:Math.round(t3-t),admitted:batches.reduce((s,b)=>s+b.admitted,0),held:mixed?k*size:0}
 assert.equal(result.admitted+result.held,k*size);runs.push(result);console.log(JSON.stringify(result))
}
await run(1,600,1,true)
for(let i=0;i<5;i++){await run(1,600,1);await run(4,150,1);await run(4,600,1);await run(4,600,4)}
writeFileSync(file,JSON.stringify({version:(await one(db,'select version()')).version,runs},null,2))
api.close();await db.end();await reader.end()

````

## Restart verifier

`e2e/verify.mjs`

<!-- source e2e/verify.mjs 3621 f12cb33b0e2ccdb915bdb73306af20a57bb67be3381f2313642d6c7cd1ba3582 -->
````js
import {readFileSync,writeFileSync} from 'node:fs'
import assert from 'node:assert/strict'
import pg from 'pg'
const dir=process.argv[2]
assert.match(dir,/^\/tmp\/admit-check\.[a-zA-Z0-9]{8}$/)
const c=new pg.Client({host:'127.0.0.1',port:Number(process.argv[3]),database:'trialdb',user:'trial',ssl:false,password:readFileSync(dir+'/key','utf8').trim()})
await c.connect()
const q=async s=>(await c.query(s)).rows
assert.equal((await q('show data_directory'))[0].data_directory,dir+'/pg')
const get=n=>JSON.parse(readFileSync('results/'+n+'.json','utf8'))
const {receipts,final,allDecisions,traces,runs,transitions}=get('db-checks')
const identical=async()=>{
 for(const [table,order,expected] of [
 ['pipeline.admin_control_events','id',receipts],['pipeline.d74_row_dispositions','batch_id,row_number',allDecisions],['pipeline.admit_stage_trace','id',traces],['pipeline.admit_ready_runs','id',runs],['fixture.audit','id',transitions],
 ['catalogue.course_fees','fee_year',final.fees],['catalogue.course_intakes','start_date',final.intakes],['catalogue.profile','course_id',final.profiles],['catalogue.courses','id',final.courses]]){
 const rows=await q('select to_jsonb(t) as r from '+table+' t order by '+order)
 if(table.startsWith('catalogue.'))assert.deepEqual(rows.map(x=>x.r),expected)
 else assert.deepEqual(JSON.parse(JSON.stringify(await q('select * from '+table+' order by '+order))),expected)
 }
}
await identical()
const check=async()=>q(`with live as (
select 'fees' area,id::text target,to_jsonb(f) obj from catalogue.course_fees f
union all select 'intakes',id::text,to_jsonb(i) from catalogue.course_intakes i)
select l.target from live l
left join pipeline.admin_control_events e on e.target=l.target and e.area=l.area
left join pipeline.d74_row_dispositions d on d.receipt_id=e.id
left join pipeline.evidence_artifacts a on a.id=d.evidence_id
left join pipeline.admit_stage_trace t on t.job_id=(e.detail->>'reader_job_id')::uuid and t.field=e.area and t.detail->'batch_ids' ? d.batch_id::text
where e.id is null or t.id is null or d.reason is distinct from 'ADMITTED' or e.detail->'after' is distinct from l.obj
or d.sha256 is distinct from encode(sha256(convert_to(a.raw_text,'UTF8')),'hex') or a.id is null`)
assert.deepEqual(await check(),[])
const faults=[]
for(const [test,sql] of Object.entries({
 wrong_amount:'update catalogue.course_fees set amount=amount+1 where fee_year=2028',
 lost_receipt:"delete from pipeline.admin_control_events where target in(select id::text from catalogue.course_fees where fee_year=2028)",
 lost_trace:"delete from pipeline.admit_stage_trace where field='fees'",
 wrong_decision:"update pipeline.d74_row_dispositions set reason='OTHER' where receipt_id is not null",
 wrong_evidence:"update pipeline.evidence_artifacts set raw_text='altered' where id in(select evidence_id from catalogue.course_fees)"})){
 await q('begin');await q(sql);const failed=await check();assert.ok(failed.length>0);await q('rollback');assert.deepEqual(await check(),[]);faults.push({test,failed,rolledBack:true})
}
await identical()
const deletes=transitions.filter(t=>t.stage==='test_delete')
const liveIds=[...final.fees,...final.intakes].map(r=>r.id)
assert.deepEqual(receipts.map(e=>e.target).sort(),[...liveIds,...deletes.map(e=>e.info.id)].sort())
const report={...get('summary'),restart:'verified',catalogueVerified:liveIds.length,deliberatelyDeleted:deletes.length,negativeControls:faults.length,unmatched:0}
writeFileSync('results/controls.json',JSON.stringify(faults,null,2))
writeFileSync('results/summary.json',JSON.stringify(report,null,2))
console.log(report)
await c.end()

````

## Offline replay

`diagnose.test.mjs`

<!-- source diagnose.test.mjs 1840 dddea2abddcd825437cc50c663fc0097ca11591f8442979367ccb3498e04517b -->
````js
// Offline replay of exported synthetic queue transitions. No database or network.
import {readFileSync} from 'node:fs'
import assert from 'node:assert/strict'
import test from 'node:test'
const {claims,offers}=JSON.parse(readFileSync(new URL('./offers.json',import.meta.url)))
function reconcile(claims,offers){
 const groups=new Map()
 for(const [run,job,field,item] of claims){
  const key=JSON.stringify([run,job,field])
  if(!groups.has(key))groups.set(key,[])
  groups.get(key).push(item)
 }
 const gaps=[]
 for(const [id,run,job,field,count,reported] of offers){
  const key=JSON.stringify([run,job,field])
  const observed=groups.get(key)
  if(!observed || observed.length!==count || new Set(observed).size!==count)
   throw Error('Undiagnosed: inconsistent transition count for offer '+id)
  groups.delete(key)
  const sort=a=>[...a].sort((a,b)=>a-b)
  if(JSON.stringify(sort(observed))!==JSON.stringify(sort(reported)))
   gaps.push([id,observed])
 }
 if(groups.size)throw Error('Undiagnosed: missing offer')
 return gaps
}
test('35 recorded offers, 5 retry traces missing item references',()=>{
 assert.equal(offers.length,35)
 assert.deepEqual(reconcile(claims,offers),[[14,[34]],[16,[35]],[18,[36]],[22,[38]],[23,[38]]])
})
test('order is immaterial and a corrected projection reconciles',()=>{
 const fixed=offers.map(([id,r,j,f,n])=>[id,r,j,f,n,claims.filter(([a,b,c])=>a===r&&b===j&&c===f).map(x=>x[3])])
 assert.deepEqual(reconcile(claims.slice().reverse(),fixed),[])
})
test('a vanished offer remains unexplained',()=>assert.throws(()=>reconcile(claims,offers.slice(1)),/missing offer/))
test('a missing transition cannot pass',()=>assert.throws(()=>reconcile(claims.slice(1),offers),/inconsistent/))
test('a duplicate transition cannot pass',()=>assert.throws(()=>reconcile([...claims,claims[0]],offers),/inconsistent/))

````

## Offer and transition projection

`offers.json`

<!-- source offers.json 1899 990c085afaa4614f298cda4472c808144809d638b6b5d92f20ea918c71065593 -->
````json
{"claims":[[1,1,"intakes",2],
[1,1,"intakes",3],
[1,1,"fees",1],
[5,2,"fees",7],
[7,3,"intakes",14],
[7,3,"intakes",15],
[8,4,"intakes",17],
[8,4,"intakes",18],
[9,5,"fees",19],
[9,5,"intakes",20],
[9,5,"intakes",21],
[10,6,"intakes",23],
[10,6,"intakes",24],
[11,7,"intakes",26],
[11,7,"intakes",27],
[11,7,"fees",25],
[12,8,"intakes",29],
[12,8,"intakes",30],
[13,9,"intakes",32],
[13,9,"intakes",33],
[13,9,"fees",31],
[14,10,"intakes",34],
[16,10,"intakes",34],
[17,11,"intakes",35],
[18,11,"intakes",35],
[19,12,"intakes",36],
[20,12,"intakes",36],
[22,13,"intakes",37],
[23,14,"intakes",38],
[24,14,"intakes",38],
[25,14,"intakes",38],
[27,15,"fees",39],
[27,15,"intakes",40],
[28,16,"intakes",42],
[28,16,"fees",41],
[30,17,"intakes",43],
[31,18,"intakes",44],
[32,19,"intakes",45],
[34,20,"intakes",48],
[34,20,"intakes",49],
[34,20,"fees",47],
[35,20,"fees",47],
[36,20,"intakes",49],
[38,21,"intakes",50]],"offers":[[1,1,1,"intakes",2,[2,3]],
[2,1,1,"fees",1,[1]],
[3,5,2,"fees",1,[7]],
[4,7,3,"intakes",2,[14,15]],
[5,8,4,"intakes",2,[17,18]],
[6,9,5,"fees",1,[19]],
[7,9,5,"intakes",2,[20,21]],
[8,10,6,"intakes",2,[23,24]],
[9,11,7,"intakes",2,[26,27]],
[10,11,7,"fees",1,[25]],
[11,12,8,"intakes",2,[29,30]],
[12,13,9,"intakes",2,[32,33]],
[13,13,9,"fees",1,[31]],
[14,14,10,"intakes",1,[]],
[15,16,10,"intakes",1,[34]],
[16,17,11,"intakes",1,[]],
[17,18,11,"intakes",1,[35]],
[18,19,12,"intakes",1,[]],
[19,20,12,"intakes",1,[36]],
[21,22,13,"intakes",1,[37]],
[22,23,14,"intakes",1,[]],
[23,24,14,"intakes",1,[]],
[24,25,14,"intakes",1,[38]],
[25,27,15,"fees",1,[39]],
[26,27,15,"intakes",1,[40]],
[27,28,16,"intakes",1,[42]],
[28,28,16,"fees",1,[41]],
[29,30,17,"intakes",1,[43]],
[30,31,18,"intakes",1,[44]],
[31,32,19,"intakes",1,[45]],
[32,34,20,"intakes",2,[48,49]],
[33,34,20,"fees",1,[47]],
[34,35,20,"fees",1,[47]],
[35,36,20,"intakes",1,[49]],
[36,38,21,"intakes",1,[50]]]}

````

## Integration scenarios

`e2e/run.mjs`

<!-- source e2e/run.mjs 22723 795ece4eacc668a5b6ba7c5fa25d67a947a9f7db7a8036199ab818609cf3986a -->
````js
import pg from 'pg'
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {readFileSync,writeFileSync,mkdirSync,existsSync} from 'node:fs'
import {createHash,randomUUID} from 'node:crypto'
import {readFields,plainText} from './supabase/functions/coverage-sweep/ondemand.ts'
import {readPageText} from './supabase/functions/coverage-sweep/page-text.ts'
import {d74Proof} from './supabase/functions/coverage-sweep/d74-proof.ts'
const host=process.argv[2]
assert.match(host,/^\/tmp\/admit-check\.[a-zA-Z0-9]{8}$/)
assert.ok(existsSync(host+'/pg/PG_VERSION'))
async function connect(database='postgres'){
 const c=new pg.Client({host:'127.0.0.1',password:readFileSync(host+'/key','utf8').trim(),database,port:Number(process.argv[3]),user:'trial',ssl:false})
 await c.connect()
 const [a]=(await c.query("select inet_server_addr() ip,current_setting('data_directory') d")).rows
 assert.equal(a.ip,'127.0.0.1');assert.equal(a.d,host+'/pg')
 return c
}
const read=f=>readFileSync(f,'utf8'), sha=s=>createHash('sha256').update(s).digest('hex')
mkdirSync('results',{recursive:true})
const output=(n,v)=>writeFileSync('results/'+n+'.json',JSON.stringify(v,null,2)+'\n')
const fixture='tests/fixtures/s1955/', m='supabase/migrations/'
const base=execFileSync('python3',['-I',fixture+'extract.py','.'],{encoding:'utf8'})
const tick=read(m+'20261217140000_cf247_s1955_engine_admission_decision_consolidation.sql')
const master=await connect()
const tests=read(fixture+'expected.tsv').trim().split('\n').filter(l=>!l.startsWith('#')&&!l.startsWith('kind')).map(l=>l.split('\t'))
const matrix=[]
for(const name of ['beforefix','afterfix','trialdb']){
 await master.query('create database '+name)
 const cx=await connect(name)
 await cx.query(read(fixture+'stubs.sql'))
 await cx.query(base)
 if(name!=='beforefix')await cx.query(tick)
 await cx.query(read(fixture+'scenarios.sql'))
 if(name!=='trialdb'){
 for(const [kind,id,before,after] of tests){
 const fn=kind==='case'?'run_case':kind==='identity'?'identity_case':'sequence_case'
 const actual=(await cx.query('select fixture.'+fn+'($1) x',[id])).rows[0].x
 assert.equal(actual,name==='beforefix'?before:after,id)
 matrix.push({name,id,actual})
 }}
 await cx.end()
}
assert.equal(matrix.length,78);output('regression',matrix);console.log('39 before and 39 after matched')
await master.end()
const db=await connect('trialdb')
const q=async(sql,args=[])=> (await db.query(sql,args)).rows
const one=async(...args)=>(await q(...args))[0]
console.log(await one("select version(),md5(prosrc) tick from pg_proc where oid='security.admit_ready_tick_v1()'::regprocedure"))
const lines=(file,a,b)=>read(m+file).split('\n').slice(a-1,b).join('\n')
const queue='20261217000000_cf247_s1944_engine_proof_to_admission.sql', proofSql='20261214190000_cf247_pr_j2_dated_fields_in_container.sql'
await db.query(read('schema.sql'))
await db.query(lines(proofSql,75,96)+ '\n'+lines(proofSql,102,157))
await db.query('create trigger capture after insert on pipeline.reader_job_item_results for each row execute function security.d74_candidate_capture_tg_v1()')
await db.query(lines(queue,229,277))
await db.query(lines('20261216233000_cf247_s1943_engine_admit_what_is_missing.sql',175,189))
await db.query(lines(queue,188,197))
await db.query(read('adapter.sql'))
const rules={v:2,registrations:{'999999Z':['40000000-0000-0000-0000-000000000001']},page_heading_chars:300,calendar_editions:[],domestic_view_patterns:['/domestic/'],intakes:{date_formats:['FMDD FMMonth YYYY'],year_sources:['quote'],calendar:null},fees:{allowed_periods:['annual'],basis_rx:'per year',aud_rx:'AUD ',foreign_rx:'USD|EUR',year_sources:['quote'],amount_forms:['{whole}'],period_patterns:[]}}
const mapping={fee:{period:'annual'},patterns:{fee:'{year} international tuition (?:AUD|USD) ([0-9]+) per year',cricos:'CRICOS ([0-9]{6}[A-Z])',intakes:[{kind:'dated',re:'(?<period>Start [ABC]): (?<day>[0-9]+) (?<month>[A-Za-z]+) (?<year>{year})'}]}}
const url='https://synthetic.example/international/demo'
const course=rules.registrations['999999Z'][0]
function source(y,fee,starts,code='999999Z'){
 return ['International students CRICOS '+code,fee?y+' international tuition '+fee+' per year':'',...starts.map(x=>'Start '+x+' '+y)].filter(Boolean).join('. ')
}
function parse(raw,year){
 const fields=readFields(plainText(raw),mapping,year,url,raw)
 const prepared_page=readPageText(raw,url,{})
 const snapshot={...rules,year,rules_sha:sha(JSON.stringify({rules,year}))}
 return {...fields,d74_proof:d74Proof(fields,prepared_page.text,url,snapshot),prepared_page}
}
const other=await connect('trialdb')
const view=async(sql,args=[])=>(await other.query(sql,args)).rows
const snapshot=async()=> (await view(`select
 (select jsonb_agg(to_jsonb(f) order by fee_year) from catalogue.course_fees f) fees,
 (select jsonb_agg(to_jsonb(i) order by start_date) from catalogue.course_intakes i) intakes,
 (select jsonb_agg(to_jsonb(p) order by course_id) from catalogue.profile p) profiles,
 (select jsonb_agg(to_jsonb(c) order by id) from catalogue.courses c) courses`))[0]
const original=await snapshot(),results=[]
const event=(job,stage,info)=>q('insert into fixture.audit(job,stage,info) values($1,$2,$3)',[job,stage,JSON.stringify(info)])
const A='A: 22 February', B='B: 19 July', p27=source(2027,'AUD 38905',[A,B])
const extract=async(raw,year,ev=randomUUID())=>{
 const job=randomUUID(), result=parse(raw,year), hash=sha(raw)
 await q('begin')
 await q('update fixture.parameters set yr=$1,fault=$2',[year,''])
 await q("insert into pipeline.evidence_artifacts values ($1,fixture.k('P'),'{}',$2,$3) on conflict do nothing",[ev,hash,raw])
 await event(job,'reader',{hash,year,code:result.cricos,fee:result.fee_status,intake:result.intake_status})
 await q("insert into pipeline.reader_job_item_results(job_id,evidence_id,status,output,route,evidence_sha256,reader_version,reader_build) values($1,$2,'ok',$3,'fields_v1',$4,'fixture-1','907fecdfb')",[job,ev,result,hash])
 const proofs=await q("select * from fixture.proofs where stored_by_job=$1 order by field,ordinal",[job])
 const queued=await q('select * from pipeline.admit_ready_items where job_id=$1 order by id',[job])
 const n=result.d74_proof.rows.reduce((n,f)=>n+(f.field==='fees'?1:f.field==='intakes'?f.rows.length:0),0)
 assert.equal(proofs.length,queued.length)
 for(const f of proofs){
  const g=result.d74_proof.rows.find(g=>g.field===f.field)
  assert.equal(f.evidence_sha256,hash);assert.equal(f.evidence_id,ev)
  const row=g.rows?.[f.ordinal-1]
  assert.deepEqual(f.checks,{...g.checks,...row?.checks})
  assert.deepEqual(f.value,row?.fact??{amount:g.amount,period:g.period})
  assert.equal(f.quote,row?.fact.quote??g.quote)
  assert.ok(queued.some(i=>i.source===f.src&&i.source_row_id===f.id))
 }
 await event(job,'proof_and_queue',{n,records:queued.map(i=>i.id)})
 await q("insert into fixture.writer_rows select stored_by_job,evidence_id,ordinal,fixture.k('C1'),null from pipeline.d74_proved_rows where stored_by_job=$1 and field='intakes' and $2='999999Z'",[job,result.cricos])
 await q('commit')
 return {job,ev,year,raw,hash,result,proofs,queued,n}
}
const run=async(name,input,expected,fault='',rollback=false)=>{
 const {job,ev,year,hash}=input
 const before=await snapshot()
 const receipts=async()=>view("select * from pipeline.admin_control_events where detail->>'reader_job_id'=$1 order by id",[job])
 const old=await receipts()
 const eventsBefore=await view('select count(*) n from pipeline.admit_stage_trace')
 await q('begin')
 await q('update fixture.parameters set fault=$1',[fault])
 const tick=(await one('select security.admit_ready_tick_v1() v')).v
 const runId=(await one('select max(id) id from pipeline.admit_ready_runs')).id
 const pending=await q("select * from pipeline.admin_control_events where detail->>'reader_job_id'=$1",[job])
 assert.deepEqual(await snapshot(),before)
 assert.deepEqual(await receipts(),old)
 await q(rollback?'rollback':'commit')
 const state=await snapshot()
 assert.deepEqual(state.profiles,original.profiles);assert.deepEqual(state.courses,original.courses)
 for(const f of ['fees','intakes'])for(const row of before[f]??[])assert.deepEqual(state[f].find(x=>x.id===row.id),row)
 const items=await view('select *,security.admission_item_diagnose_v1(id) diagnosis from pipeline.admit_ready_items where job_id=$1 order by id',[job])
 const trace=await view('select * from pipeline.admit_stage_trace where run_id=$1 order by id',[runId])
 const newEvents=(await receipts()).slice(old.length)
 const decisions=await view('select d.*,b.field from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on d.batch_id=b.id where b.job_id=$1',[job])
 console.log(name,items.map(i=>i.state+'/'+i.reason).join(','),'events',newEvents.length,'traces',trace.length)
 assert.equal(newEvents.length,expected,name)
 assert.equal(['fees','intakes'].reduce((n,k)=>n+(state[k]?.length||0)-(before[k]?.length||0),0),expected)
 if(rollback){assert.ok(pending.length>old.length);assert.deepEqual(eventsBefore,await view('select count(*) n from pipeline.admit_stage_trace'));assert.equal(decisions.length,0)}
 if(!expected)assert.deepEqual(state,before)
 for(const item of items){
  assert.equal(item.diagnosis.found,true);assert.equal(item.diagnosis.trace,'ar:'+item.id)
  for(const k of ['state','reason','offers','attempts','field','ordinal'])assert.equal(item.diagnosis.key[k],item[k])
  if(item.state!=='written')assert.equal(item.receipt_id,null)
 }
 for(const tr of trace){
  assert.equal(tr.job_id,job);assert.equal(tr.kind,'offer')
  assert.equal(tr.detail.written,newEvents.filter(e=>e.area===tr.field).length)
  if(tr.detail.writer_state==='done' && !fault){
   const matched=items.filter(i=>i.field===tr.field&&i.run_id===runId)
   assert.deepEqual(tr.detail.items,matched.map(i=>Number(i.id)))
   assert.equal(tr.detail.claimed,matched.length)
   for(const i of matched)assert.ok(tr.detail.settled[i.settled_by+':'+i.reason]>0)
  }
 }
 for(const e of newEvents){
  const d=e.detail,i=items.find(i=>Number(i.id)===d.item),disp=decisions.find(x=>x.receipt_id===e.id)
  assert.equal(e.action,'pilot_write_v1');assert.equal(i.state,'written');assert.equal(i.reason,'ADMITTED')
  assert.equal(i.receipt_id,e.id);assert.equal(i.batch_id,d.batch);assert.equal(disp.reason,'ADMITTED')
  assert.equal(disp.course_id,course);assert.equal(disp.batch_id,d.batch);assert.equal(disp.evidence_id,ev)
  assert.equal(disp.sha256,hash);assert.equal(disp.quote,d.quote);assert.ok(input.raw.includes(d.quote))
  assert.equal(d.evidence.id,ev);assert.equal(d.evidence.sha256,hash);assert.equal(d.reader_job_id,job)
  assert.equal(d.row_id,e.target);assert.equal(d.after.course_id,course);assert.equal(d.after.evidence_id,ev)
  assert.deepEqual(state[e.area].find(x=>x.id===e.target),d.after)
  assert.ok(trace.some(t=>t.field===e.area&&t.detail.batch_ids.includes(d.batch)))
  assert.equal(i.diagnosis.prior_decision.receipt,true)
  assert.equal(d.after.fee_year??d.after.intake_year,year)
 }
 const ack={committed:!rollback,verified:newEvents.map(e=>({receipt:e.id,field:e.area,id:e.target})),rolledBack:rollback}
 await event(job,'independent_readback',{name,ack})
 results.push({runId,name,job,ev,year,hash,before,state,items,decisions,trace,tick,ack,events:newEvents})
 return results.at(-1)
}
const seed=await extract(p27,2027)
output('container',seed)
const first=await run('two fields',seed,3)
assert.equal(first.state.fees[0].amount,38905)
assert.deepEqual(first.state.intakes.map(x=>x.start_date),['2027-02-22','2027-07-19'])
const del=async (field,yr,val)=>{
 const pre=await snapshot()
 const d=field==='fees'?await q('delete from catalogue.course_fees where course_id=$1 and fee_year=$2 returning *',[course,yr]):
 await q('delete from catalogue.course_intakes where course_id=$1 and intake_year=$2 and start_date=$3 returning id',[course,yr,val])
 assert.equal(d.length,1);const next=await snapshot()
 const compare=structuredClone(pre);compare[field]=compare[field].filter(x=>x.id!==d[0].id);if(!compare[field].length)compare[field]=null
 assert.deepEqual(compare,next)
 await event(null,'test_delete',{field,id:d[0].id,yr})
}
const due=async x=>{const r=await q("update pipeline.admit_ready_items set next_at=now()-interval '1 second' where job_id=$1 and state='ready' and next_at>now() returning id",[x.job]);assert.ok(r.length);await event(x.job,'test_clock_advanced',r)}
const expectReason=(result,reason)=>assert.ok(result.items.some(i=>i.reason===reason),reason)
const replay=await extract(p27,2027,seed.ev);assert.equal(replay.queued.length,0)
await run('same evidence replay',replay,0)
const duplicate=await run('identical new submission',await extract(p27,2027),0)
assert.equal(duplicate.items.filter(i=>i.reason==='FIELD_HELD_LEFT_TO_SWEEP').length,3)
await del('fees',2027)
const dedup=await extract(p27,2027,seed.ev)
assert.equal(dedup.n,3);assert.equal(dedup.queued.length,0)
await run('unchanged evidence after fee delete (capture suppresses queue)',dedup,0)
const single=await run('fee only restore from fresh evidence ID',await extract(p27,2027),1)
assert.equal(single.state.fees[0].amount,38905)
assert.deepEqual(single.state.intakes,first.state.intakes)
await del('intakes',2027,'2027-07-19')
const blocked=await run('baseline partial year',await extract(p27,2027),0)
assert.equal(blocked.items.filter(i=>i.field==='intakes'&&i.reason==='FIELD_HELD_LEFT_TO_SWEEP').length,2)
assert.equal(blocked.trace.length,0)
// Test-only alternative: apply year-level eligibility for the course, let the writer decide each date.
await db.query(`create or replace function security.admit_field_missing_v1(p_course uuid,p_field text,p_year integer)
returns boolean language sql stable set search_path='' as $$
 select case when p_field='intakes' then exists(select from catalogue.courses where id=p_course and lifecycle_status='active' and open_to_international)
 else security.admit_course_lacks_v1(p_course,p_field,p_year) end $$`)
const fixed=await run('date comparison restores July',await extract(p27,2027),1)
assert.equal(fixed.state.intakes[1].start_date,'2027-07-19');assert.deepEqual(fixed.state.intakes[0],first.state.intakes[0])
expectReason(fixed,'FIELD_ALREADY_FILLED')
await run('both dates unchanged',await extract(p27,2027),0)
const history=await snapshot()
const p28=source(2028,'AUD 40200',['A: 21 February','B: 17 July'])
const roll=await run('2028 fee and intakes',await extract(p27+'. '+p28,2028),3)
assert.deepEqual(roll.state.fees.map(x=>x.amount),[38905,40200])
assert.deepEqual(roll.state.intakes.map(x=>x.start_date),['2027-02-22','2027-07-19','2028-02-21','2028-07-17'])
await run('2028 repeat',await extract(p28,2028),0)
await del('fees',2028)
await run('2028 fee restore',await extract(p28,2028),1)
await del('intakes',2028,'2028-02-21')
await run('2028 single intake restore',await extract(p28,2028),1)
await del('fees',2028);await del('intakes',2028,'2028-07-17')
const two=await run('2028 two missing fields restored',await extract(p28,2028),2)
assert.deepEqual(two.state.fees.map(x=>x.amount),[38905,40200])
assert.deepEqual(two.state.intakes.map(x=>x.start_date),roll.state.intakes.map(x=>x.start_date))
const checkPrior=async()=>{const s=await snapshot();assert.deepEqual(s.intakes.filter(x=>x.intake_year===2027),history.intakes);assert.deepEqual(s.fees.filter(x=>x.fee_year===2027),history.fees)}
await checkPrior()
const only=async y=>extract(source(y,null,[A]),y)
const retry=await only(2029)
const miss=await run('writer returns no decision',retry,0,'omit')
expectReason(miss,'NO_WRITER_DECISION_RETRY')
assert.equal(miss.items[0].settle_detail.current_row,'eligible')
assert.equal(miss.trace[0].detail.no_decision.no_decision.NO_WRITER_DECISION_RETRY,1)
assert.equal(miss.items[0].offers,1)
const early=await run('before retry due',retry,0)
assert.equal(early.trace.length,0)
await due(retry)
const ok=await run('same queue key after retry',retry,1)
assert.equal(ok.items[0].offers,2);assert.equal(ok.items[0].id,miss.items[0].id)
console.log('retry trace',miss.trace[0].detail)
assert.deepEqual(miss.trace[0].detail.items,[])
assert.deepEqual(miss.trace[0].detail.settled,{})
for(const [y,fault] of [[2030,'receipt'],[2031,'after_receipt']]){
 const z=await only(y)
 const f=await run('forced '+fault,z,0,fault)
 assert.equal(f.decisions.length,0);assert.equal(f.items[0].state,'ready')
 assert.equal(f.trace[0].detail.writer_state,'error')
 assert.match(f.trace[0].detail.writer_reason,/forced failure/);assert.deepEqual(f.trace[0].detail.items,[])
 await due(z);await run('retry '+fault,z,1)
}
const rollback=await only(2032)
await run('rollback after settlement',rollback,0,'',true)
await run('reoffer after rollback',rollback,1)
const cap=await only(2033)
for(let i=1;i<=3;i++){
 const c=await run('retry bound '+i,cap,0,'omit')
 assert.equal(c.items[0].offers,i)
 expectReason(c,i===3?'NO_WRITER_DECISION_AFTER_RETRIES':'NO_WRITER_DECISION_RETRY')
 if(i<3)await due(cap)
}
assert.equal((await run('retry bound remains held',cap,0)).trace.length,0)
const mixed=await run('USD fee held while intake succeeds',await extract(source(2034,'USD 39333',[A]),2034),1)
assert.equal(mixed.events[0].area,'intakes');expectReason(mixed,'PROOF_HELD')
const idFail=await run('unknown registration',await extract(source(2035,'AUD 39999',[A],'999998Z'),2035),0)
assert.ok(idFail.items.every(i=>i.reason==='IDENTITY_HELD'))
const oldYear=await extract(p27,2036);assert.equal(oldYear.queued.length,0);await run('prior year source',oldYear,0)
const changed=await only(2037)
await q("update pipeline.evidence_artifacts set raw_text=raw_text||' changed' where id=$1",[changed.ev])
expectReason(await run('evidence changed before write',changed,0),'STALE_EVIDENCE')
const badDate=await run('impossible date',await extract(source(2038,null,['A: 31 February']),2038),0)
expectReason(badDate,'PROOF_HELD')
const conflicting=await run('conflicting date held for same period',await extract(source(2028,null,['B: 25 July']),2028),0)
expectReason(conflicting,'DATE_CONFLICT')
const heldFee=await run('new amount for existing year',await extract(source(2028,'AUD 50200',[]),2028),0)
expectReason(heldFee,'FIELD_HELD_LEFT_TO_SWEEP')
await checkPrior()
// Repeat same artefact. Only allow a test deletion with a matching historical receipt,
// an unchanged source, a still-absent destination and the same course. Preserve the old decision.
const repair=async(x,field,ordinal)=>{
 const old=await one(`select i.*,e.target,e.detail from pipeline.admit_ready_items i join pipeline.admin_control_events e on e.id=i.receipt_id
 where i.job_id=$1 and i.evidence_id=$2 and i.course_id=$3 and i.field=$4 and i.ordinal is not distinct from $5 and i.state='written'`,[x.job,x.ev,course,field,ordinal])
 assert.ok(old)
 const missing=await one("select exists(select from fixture.audit where stage='test_delete' and info->>'id'=$1) ok",[old.target])
 assert.equal(missing.ok,true)
 assert.equal(old.detail.evidence.sha256,x.hash)
 const repeated=await extract(x.raw,x.year,x.ev)
 assert.equal(repeated.queued.length,0);assert.deepEqual(repeated.result,x.result)
 const check=await snapshot()
 assert.ok(!(check[field]||[]).some(row=>row.course_id===course&&(field==='fees'?row.fee_year===x.year:row.start_date===old.detail.after.start_date)))
 await q('begin')
 await event(x.job,'test_restore_original_proof',old)
 const updated=await q(`update pipeline.admit_ready_items set state='ready',receipt_id=null,receipt_ids=null,receipt_at=null,batch_id=null,reason=null,run_id=null,selected_at=null,settled_by=null,checked_at=null,next_at=null
 where id=$1 and receipt_id=$2 and state='written' returning id`,[old.id,old.receipt_id])
 assert.equal(updated.length,1);await q('commit')
 const r=await run('original evidence restores '+field,x,1)
 assert.equal(r.events[0].detail.item,Number(old.id))
 assert.notEqual(r.events[0].target,old.target);assert.notEqual(r.events[0].id,old.receipt_id)
 const {id:prev,...was}=old.detail.after,{id:next,...now}=r.events[0].detail.after
 assert.deepEqual(now,was)
}
const identical=await extract(source(2039,'AUD 41111',[A,B]),2039)
await run('original proof control',identical,3)
await del('fees',2039);await repair(identical,'fees',null)
await del('intakes',2039,'2039-07-19');await repair(identical,'intakes',2)
await run('original proof no change',await extract(identical.raw,2039,identical.ev),0)
// Simulate loss of the acknowledgement downstream from the database.
const lost=await only(2040)
const committed=await run('commit before lost response',lost,1)
const repeated=await extract(lost.raw,2040,lost.ev)
assert.equal(repeated.queued.length,0)
await run('client resubmission after lost response',repeated,0)
assert.equal((await view("select count(*)::int n from pipeline.admin_control_events where detail->>'reader_job_id'=$1",[lost.job]))[0].n,1)
await checkPrior()
const transitions=await view('select * from fixture.audit order by id')
const traces=await view('select * from pipeline.admit_stage_trace order by id')
const receipts=await view('select * from pipeline.admin_control_events order by id')
const allDecisions=await view('select * from pipeline.d74_row_dispositions order by batch_id,row_number')
const runs=await view('select * from pipeline.admit_ready_runs order by id')
const holes=[]
for(const t of traces){
 const changes=transitions.filter(a=>a.stage==='queue_transition'&&a.job===t.job_id&&a.info.run===Number(t.run_id)&&a.info.field===t.field&&a.info.from==='claimed')
 assert.equal(changes.length,t.detail.claimed)
 const ids=changes.map(a=>a.info.item).sort((a,b)=>a-b)
 if(JSON.stringify(ids)!==JSON.stringify(t.detail.items)){
  assert.ok(changes.every(a=>a.info.to==='ready'))
  holes.push({trace:t.id,run:t.run_id,job:t.job_id,reported:t.detail.items,observed:ids,reason:changes[0].info.reason})
 }
}
for(const r of results){
 const verified=r.ack.verified
 if(!r.ack.rolledBack)assert.equal(runs.find(t=>t.id===r.runId).written,verified.length)
 for(const v of verified)assert.equal(allDecisions.filter(d=>d.receipt_id===v.receipt&&d.reason==='ADMITTED').length,1)
}
assert.equal(receipts.length,results.reduce((n,r)=>n+r.events.length,0))
assert.equal(allDecisions.filter(d=>d.reason==='ADMITTED').length,receipts.length)
assert.ok(holes.length>=3)
const final=await snapshot()
output('db-checks',{traces,holes,transitions,receipts,allDecisions,runs,final})
output('cases',results)
const summary={scenarios:results.length,offers:traces.length,missingItemLists:holes.length,receipts:receipts.length,decisions:allDecisions.length,feeRows:final.fees.length,intakeRows:final.intakes.length,regressions:matrix.length/2}
console.log(summary)
output('summary',summary)
await other.end();await db.end()

````

## schema.sql

`e2e/schema.sql`

<!-- source e2e/schema.sql 3671 0c8ea523f15ee653b9d2ebe3d5db1b7c6d234d34e0ff605919e0b15178a94dc6 -->
````sql
-- Fresh synthetic trialdb only. The schema is deliberately restricted to the tested contract.
create table pipeline.evidence_artifacts(id uuid primary key, entity_id uuid, metadata jsonb, content_hash text, raw_text text);
create function pipeline.evidence_provider_v1(uuid,jsonb,uuid) returns uuid language sql as $$select $1$$;
alter table pipeline.reader_job_item_results add column reader_version text, add column reader_build text;
create table pipeline.d74_proved_candidates(id bigserial primary key,evidence_id uuid,route text,reader_version text,stored_by_job uuid,provider_id uuid,field text,reporting_year int,evidence_sha256 text,portable boolean,why text,value jsonb,quote text,quote_start integer,checks jsonb,year_source text,identity jsonb,reader_build text,rules_sha text,proof_version text,created_at timestamptz default now(),unique(evidence_id,route,reader_version,field));
create table catalogue.course_fees(id uuid primary key default gen_random_uuid(), course_id uuid references catalogue.courses, fee_year int, amount numeric(12,2) check(amount>0), currency_code text default 'AUD', audience text default 'international', basis text default 'annual',period text default 'year',fee_type text default 'provider_current_tuition',status text default 'active',source_id uuid,evidence_id uuid references pipeline.evidence_artifacts,unique(course_id,fee_year,audience,fee_type));
create table catalogue.course_intakes(id uuid primary key default gen_random_uuid(),course_id uuid references catalogue.courses,intake_year int,intake_label text,start_date date not null,campus_id uuid,status text default 'active',source_id uuid,evidence_id uuid references pipeline.evidence_artifacts,confidence numeric,source_intake_key text,check(extract(year from start_date)=intake_year),unique(course_id,source_id,source_intake_key),unique nulls not distinct(course_id,start_date,campus_id));
create table catalogue.course_english_requirements(course_id uuid,status text);
create table catalogue.course_links(course_id uuid,link_type text,status text,audience text,url text,valid_from date,valid_to date);
create table catalogue.profile(course_id uuid primary key references catalogue.courses,title text, duration int, aer text, language text, notes jsonb);
insert into catalogue.profile values(fixture.k('C1'),'Synthetic design degree',36,'Test qualification','English','{"protected":true}'),(fixture.k('C2'),'Control',24,'Test certificate','French','{}');
insert into catalogue.course_registrations values(fixture.k('C1'),'CRICOS','999999Z');
create table pipeline.admin_control_events(id bigserial primary key,area text,action text,target text,detail jsonb,at timestamptz default clock_timestamp());
create table fixture.audit(id bigserial primary key,job uuid,stage text,info jsonb,at timestamptz default clock_timestamp());
create table fixture.parameters(yr int,fault text);
insert into fixture.parameters values(2027,'');
create or replace function security.d74_reporting_year_v1() returns integer language sql stable as $$select yr from fixture.parameters$$;
-- Local observer only. Preserve queue identity when the native trace loses run_id.
create function fixture.record_transition() returns trigger language plpgsql as $$
begin
 insert into fixture.audit(job,stage,info) values(new.job_id,'queue_transition',
 jsonb_build_object('item',new.id,'from',old.state,'to',new.state,'reason',new.reason,'run',coalesce(new.run_id,old.run_id),'receipt',new.receipt_id,'field',new.field,'ordinal',new.ordinal));
 return new;
end $$;
create trigger observe after update of state on pipeline.admit_ready_items for each row execute function fixture.record_transition();

````

## prepare.py

`e2e/prepare.py`

<!-- source e2e/prepare.py 638 8d7f94b71d0299233e5b33d06116ba440ec647e39075898770f5342f12fa1ffb -->
````python
"""Load just the pinned Pilot inputs from a local git clone without changing it."""
import hashlib,subprocess,pathlib,sys
root=pathlib.Path(__file__).resolve().parent
for entry in (root/'inputs.sha256').read_text().splitlines():
    want,path=entry.split('  ')
    out=root/path
    assert out.resolve().is_relative_to(root) and path.startswith(('tests/fixtures/','supabase/'))
    data=subprocess.check_output(['git','-C',sys.argv[1],'show','907fecdfba501c9c0b1deb8e695bea480858d938:'+path])
    if hashlib.sha256(data).hexdigest()!=want: raise ValueError(path)
    out.parent.mkdir(exist_ok=True,parents=True)
    out.write_bytes(data)

````

## inputs.sha256

`e2e/inputs.sha256`

<!-- source e2e/inputs.sha256 1869 c08af3a76af7e9a25b38de2e8a2174aafe6468f4fea3b078ba949f1201b27bdc -->
````
99e5c685e564f72c7e90ab455719ccab4562cf80f29f6081da7f763ad3f2c962  supabase/functions/coverage-sweep/d74-proof.ts
6d310dcb9f747852628d35f1a3ee149cda7dc2220d49a35cba1150d4316a2d0b  supabase/functions/coverage-sweep/ondemand.ts
007809117e01f5cd23d78ecb70e36319014136268123fe94c66aaec4233ba5af  supabase/functions/coverage-sweep/page-meta.ts
9bc565d83c5423a300d5be0e3db04a6220b804c8ef17babf20453ebfd32df90a  supabase/functions/coverage-sweep/page-text.ts
e644693b3f1fdf8514dc391dc3450357f8e8bc31c47182cbbe148bc370b44d93  supabase/migrations/20261214100000_cf247_gold1_d74_fast_candidates_judge_once.sql
232663c44c945c2f6c7d4ccc7bd8014b26f46b1efd364b71fa803410197c5793  supabase/migrations/20261214190000_cf247_pr_j2_dated_fields_in_container.sql
381be19bec8eeff7b90d26b9936cacf3414f391b6ddcbce3df91a7781a061f43  supabase/migrations/20261215030000_cf247_d74_retry_after_hold_clears.sql
9696d23dda52e6ce3e102589b4fa9716712a01d19d8f29d3ac56219f4902d2dc  supabase/migrations/20261216233000_cf247_s1943_engine_admit_what_is_missing.sql
871d8e9fe617b9ce372b7e6a4c0132587acb7c0a5e18076d2e8a3456862eee3d  supabase/migrations/20261217000000_cf247_s1944_engine_proof_to_admission.sql
45e834dc9989ebc888f38f7e1cefae41ddb860241321ccf806a043bdf1d69bd3  supabase/migrations/20261217130000_cf247_s1954_engine_admission_stage_trace.sql
6aa1a73944a75e1367bee8cf36c3025b375e45357c759e2188effea37ab21fc6  supabase/migrations/20261217140000_cf247_s1955_engine_admission_decision_consolidation.sql
6ec520097e74e03c3787e3690b2a83e27febf1113fe7a8f36229233ae901ebc4  tests/fixtures/s1955/expected.tsv
3f28addc7bff9223c0d87b43e0f35d99e87f19b699ef8b5db675b291c4cb5a28  tests/fixtures/s1955/extract.py
692dca95bb1098d98d2e8929a913a7f9909ff9a1feda4b1e610faf78dc4c1bcc  tests/fixtures/s1955/scenarios.sql
477934246e8619f5490c3598a66716a61de0113f6d94fb6183212fc00c533d90  tests/fixtures/s1955/stubs.sql

````

## run.sh

`e2e/run.sh`

<!-- source e2e/run.sh 929 bda98ed2a99adf7f05e3b25a56211b6720bdb3cc0fa6a972d9dfbbe2a0cbe3d8 -->
````bash
#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
b="$PWD/node_modules/@embedded-postgres/linux-x64/native/bin"
node node_modules/@embedded-postgres/linux-x64/scripts/hydrate-symlinks.js
d=$(mktemp -d /tmp/admit-check.XXXXXXXX)
trap '"$b/pg_ctl" -D "$d/pg" -m fast -w stop >/dev/null 2>&1 || true; rm -rf "$d"' EXIT
openssl rand -hex 24 > "$d/key"
port=$(node -e "let s=require('net').createServer();s.listen(0,'127.0.0.1',()=>{console.log(s.address().port);s.close()})")
"$b/initdb" -D "$d/pg" --locale=C -E UTF8 -U trial --auth-local=trust --auth-host=scram-sha-256 --pwfile="$d/key" >/dev/null
"$b/pg_ctl" -D "$d/pg" -o "-h 127.0.0.1 -k '' -p $port" -l "$d/log" -w start >/dev/null || { cat "$d/log"; exit 1; }
node run.mjs "$d" "$port"
"$b/pg_ctl" -D "$d/pg" -m fast -w stop >/dev/null
"$b/pg_ctl" -D "$d/pg" -o "-h 127.0.0.1 -k '' -p $port" -l "$d/log" -w start >/dev/null
node verify.mjs "$d" "$port"
python3 summarise.py

````

## summarise.py

`e2e/summarise.py`

<!-- source e2e/summarise.py 1075 24917d1d7b2fd7b5e7b73a58feeed4715a74be7d15145ed9dc97c704884eccec -->
````python
import json,csv
from pathlib import Path
r=Path('results')
cases=json.loads((r/'cases.json').read_text())
holes={h['trace'] for h in json.loads((r/'db-checks.json').read_text())['holes']}
with (r/'Admission-cases.csv').open('w',encoding='utf-8-sig',newline='') as out:
 w=csv.writer(out)
 w.writerow(['Step','Synthetic PostgreSQL test','Year','Job','Evidence','Offer trace IDs','Native trace missing item IDs','New receipts','New fee AUD or intake date','Outcome','Queue state after test','Other course fields'])
 for i,c in enumerate(cases,1):
  ts=[t['id'] for t in c['trace']]
  info=' | '.join(str(e['detail']['after'].get('amount') or e['detail']['after'].get('start_date')) for e in c['events'])
  status='ROLLBACK' if c['ack']['rolledBack'] else 'Verified write' if info else 'No new write'
  w.writerow([i,c['name'],c['year'],c['job'],c['ev'],', '.join(ts),', '.join(t for t in ts if t in holes),', '.join(e['id'] for e in c['events']),info,status,' | '.join(x['field']+' '+x['state']+' '+(x['reason'] or '') for x in c['items']) or 'No new queue item','Unchanged'])

````

## results/summary.json

`e2e/results/summary.json`

<!-- source e2e/results/summary.json 279 799cfd7bab5d3ca62553403476143309b3b8c91472678f1a840a18fc000fb37b -->
````json
{
  "scenarios": 39,
  "offers": 35,
  "missingItemLists": 5,
  "receipts": 23,
  "decisions": 38,
  "feeRows": 3,
  "intakeRows": 12,
  "regressions": 39,
  "restart": "verified",
  "catalogueVerified": 15,
  "deliberatelyDeleted": 8,
  "negativeControls": 5,
  "unmatched": 0
}
````

## results/controls.json

`e2e/results/controls.json`

<!-- source e2e/results/controls.json 2338 00de23ebb4d77e168bf8778ed394e6db4247bbd229433c633a0b8a4226047348 -->
````json
[
  {
    "test": "wrong_amount",
    "failed": [
      {
        "target": "43c8656a-fecb-40cd-ad4f-9c9f44a209d8"
      }
    ],
    "rolledBack": true
  },
  {
    "test": "lost_receipt",
    "failed": [
      {
        "target": "43c8656a-fecb-40cd-ad4f-9c9f44a209d8"
      }
    ],
    "rolledBack": true
  },
  {
    "test": "lost_trace",
    "failed": [
      {
        "target": "2cd73900-2a0c-41d5-a95c-0813b6b80d29"
      },
      {
        "target": "43c8656a-fecb-40cd-ad4f-9c9f44a209d8"
      },
      {
        "target": "dfe108f8-5e1d-4f8d-bb10-d38a79e74912"
      }
    ],
    "rolledBack": true
  },
  {
    "test": "wrong_decision",
    "failed": [
      {
        "target": "90e8e716-0566-4eaf-a918-dfd130cc81d1"
      },
      {
        "target": "2cd73900-2a0c-41d5-a95c-0813b6b80d29"
      },
      {
        "target": "43c8656a-fecb-40cd-ad4f-9c9f44a209d8"
      },
      {
        "target": "1ecc2382-9a9a-42a3-92c6-9ed7545e5e12"
      },
      {
        "target": "ada83f5c-f3e2-4090-88c4-33872343e0f4"
      },
      {
        "target": "b1231991-deb5-4460-8a7c-d9f1c9b175de"
      },
      {
        "target": "8a32900a-73f2-4e2f-9543-104bebb5c1ef"
      },
      {
        "target": "0493be0d-86ce-4e14-b926-8d1187f06278"
      },
      {
        "target": "fa9184b4-0892-4ec2-b794-47821440cc26"
      },
      {
        "target": "dad416e6-ebe4-4b69-a5a3-2134e268d1db"
      },
      {
        "target": "96ddad28-59b4-438e-8186-e31a7163143b"
      },
      {
        "target": "dfe108f8-5e1d-4f8d-bb10-d38a79e74912"
      },
      {
        "target": "d02c7a47-4ea0-405a-b8d6-645ea4c4cd2b"
      },
      {
        "target": "e5fc1014-859f-4328-a13c-e287ed40da7c"
      },
      {
        "target": "2aba640f-1489-4559-a800-7aa1b51b8e4c"
      }
    ],
    "rolledBack": true
  },
  {
    "test": "wrong_evidence",
    "failed": [
      {
        "target": "2cd73900-2a0c-41d5-a95c-0813b6b80d29"
      },
      {
        "target": "43c8656a-fecb-40cd-ad4f-9c9f44a209d8"
      },
      {
        "target": "1ecc2382-9a9a-42a3-92c6-9ed7545e5e12"
      },
      {
        "target": "dfe108f8-5e1d-4f8d-bb10-d38a79e74912"
      },
      {
        "target": "d02c7a47-4ea0-405a-b8d6-645ea4c4cd2b"
      },
      {
        "target": "e5fc1014-859f-4328-a13c-e287ed40da7c"
      }
    ],
    "rolledBack": true
  }
]
````

## setup.sql

`linkbench/setup.sql`

<!-- source linkbench/setup.sql 2992 2dfa83fc904f3efa51cd1cf309f5170a90bbc504c9decf293e3a74e417e5c702 -->
````sql
create schema security;create schema pipeline;create schema catalogue;
create table catalogue.courses(id uuid primary key,provider uuid,course_url text,updated_at timestamptz,fee int default 38888);
create table catalogue.course_links(id uuid primary key default gen_random_uuid(),course_id uuid,link_type text,url text,audience text,label text,is_primary boolean,status text,source_id uuid,evidence_id uuid,confidence numeric,last_verified_at timestamptz,created_at timestamptz,updated_at timestamptz,unique(course_id,link_type,url));
create table pipeline.evidence_artifacts(id uuid primary key,source_url text,storage_path text,captured_at timestamptz,content_hash text,course_id uuid);
create table pipeline.d74_field_batches(id uuid primary key default gen_random_uuid(),provider_id uuid,job_id uuid,field text,reporting_year int,state text,completed_at timestamptz);
create table pipeline.admin_control_events(id bigserial primary key,area text,action text,target text,detail jsonb);
create table pipeline.manual_locks(entity text,entity_id uuid,field text);
create table pipeline.coverage_course_pages(course_id uuid,evidence_id uuid,candidates jsonb,url text);
create table pipeline.d74_row_dispositions(batch_id uuid,evidence_id uuid,row_number bigint,course_id uuid,quote text,sha256 text,reason text,receipt_id bigint unique,proof_ok boolean,proposed_value jsonb,primary key(batch_id,evidence_id,row_number));
create table requests(id uuid primary key,provider uuid,digest text);
create table inbox(id bigserial primary key,provider uuid,job_id uuid,course_id uuid unique,evidence_id uuid,url text,done boolean default false);
create index pending on inbox(provider,id) where not done;
create function security.pipeline_num_v1(text,numeric) returns numeric language sql as $$select $2$$;
create function security.d74_write_stop_v1(uuid,text,int) returns text language sql as $$select null::text$$;
create function security.coverage_sweep_source(uuid) returns uuid language sql as $$select $1$$;
create function security.gdam_publish_v1(uuid[],text,text) returns void language sql as $$select$$;
-- Synthetic prequalified inputs only. No live capture, publication or platform validator.
create function security.d74_link_proofs_v1(uuid,int,int) returns table(job_id uuid,course_id uuid,evidence_id uuid,url text,sha256 text,reason text,kind text,quote text,basis text,from_evidence uuid)
language sql as $$
 select i.job_id,i.course_id,i.evidence_id,i.url,a.content_hash,
 case when a.source_url<>i.url or a.course_id<>i.course_id then 'EVIDENCE_MISMATCH'
 when c.course_url is not null and c.course_url<>i.url then 'REPLACEMENT_REQUIRES_REVIEW'
 when c.course_url=i.url then 'FIELD_ALREADY_FILLED' else 'ROW_VERIFIED' end,
 'no_link','Synthetic course','fixture',a.id
 from public.inbox i join pipeline.evidence_artifacts a on a.id=i.evidence_id
 join catalogue.courses c on c.id=i.course_id and c.provider=i.provider
 where i.provider=$1 and not i.done order by i.id limit $3
$$;

````

## writer.sha256

`linkbench/writer.sha256`

<!-- source linkbench/writer.sha256 77 23181e9ee9fa214b3cca1d40f06cf5aaac30635d7cd2ec37a77e60b88edaf038 -->
````
97922611d6ea4f3ecfa5a75c8dbd5e321094f24fc9b82128c98aba3ceb7e0b4b  writer.sql

````

## run.sh

`linkbench/run.sh`

<!-- source linkbench/run.sh 914 7fdc08004b5e67a51450d21779d689014f49616a35ed5f995e79264e9bf01295 -->
````bash
#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
b="$PWD/node_modules/@embedded-postgres/linux-x64/native/bin"
node node_modules/@embedded-postgres/linux-x64/scripts/hydrate-symlinks.js
d=$(mktemp -d /tmp/admit-check.XXXXXXXX)
trap '"$b/pg_ctl" -D "$d/pg" -m fast -w stop >/dev/null 2>&1 || true; rm -rf "$d"' EXIT
openssl rand -hex 24 > "$d/key"
port=$(node -e "let s=require('net').createServer();s.listen(0,'127.0.0.1',()=>{console.log(s.address().port);s.close()})")
"$b/initdb" -D "$d/pg" --locale=C -E UTF8 -U trial --auth-local=trust --auth-host=scram-sha-256 --pwfile="$d/key" >/dev/null
"$b/pg_ctl" -D "$d/pg" -o "-h 127.0.0.1 -k '' -p $port" -l "$d/log" -w start >/dev/null || { cat "$d/log"; exit 1; }
node test.mjs "$d" "$port"
"$b/pg_ctl" -D "$d/pg" -m fast -w stop >/dev/null
"$b/pg_ctl" -D "$d/pg" -o "-h 127.0.0.1 -k '' -p $port" -l "$d/log" -w start >/dev/null
node test.mjs "$d" "$port" verify

````

## measurements.json

`linkbench/measurements.json`

<!-- source linkbench/measurements.json 5089 6f4f0d3063f30e78d5b643ca03ea83a170af79393aa706ac33d33e861632e56d -->
````json
{
  "version": "PostgreSQL 16.16 on x86_64-pc-linux-gnu, compiled by gcc (Ubuntu 7.5.0-3ubuntu1~18.04) 7.5.0, 64-bit",
  "runs": [
    {
      "producers": 1,
      "each": 600,
      "universities": 1,
      "rows": 600,
      "batches": 6,
      "queued_ms": 45,
      "committed_ms": 94,
      "verified_ms": 119,
      "admitted": 0,
      "held": 600
    },
    {
      "producers": 1,
      "each": 600,
      "universities": 1,
      "rows": 600,
      "batches": 6,
      "queued_ms": 15,
      "committed_ms": 145,
      "verified_ms": 174,
      "admitted": 600,
      "held": 0
    },
    {
      "producers": 4,
      "each": 150,
      "universities": 1,
      "rows": 600,
      "batches": 6,
      "queued_ms": 17,
      "committed_ms": 126,
      "verified_ms": 154,
      "admitted": 600,
      "held": 0
    },
    {
      "producers": 4,
      "each": 600,
      "universities": 1,
      "rows": 2400,
      "batches": 24,
      "queued_ms": 29,
      "committed_ms": 606,
      "verified_ms": 806,
      "admitted": 2400,
      "held": 0
    },
    {
      "producers": 4,
      "each": 600,
      "universities": 4,
      "rows": 2400,
      "batches": 24,
      "queued_ms": 31,
      "committed_ms": 532,
      "verified_ms": 725,
      "admitted": 2400,
      "held": 0
    },
    {
      "producers": 1,
      "each": 600,
      "universities": 1,
      "rows": 600,
      "batches": 6,
      "queued_ms": 12,
      "committed_ms": 118,
      "verified_ms": 145,
      "admitted": 600,
      "held": 0
    },
    {
      "producers": 4,
      "each": 150,
      "universities": 1,
      "rows": 600,
      "batches": 6,
      "queued_ms": 11,
      "committed_ms": 139,
      "verified_ms": 164,
      "admitted": 600,
      "held": 0
    },
    {
      "producers": 4,
      "each": 600,
      "universities": 1,
      "rows": 2400,
      "batches": 24,
      "queued_ms": 25,
      "committed_ms": 660,
      "verified_ms": 855,
      "admitted": 2400,
      "held": 0
    },
    {
      "producers": 4,
      "each": 600,
      "universities": 4,
      "rows": 2400,
      "batches": 24,
      "queued_ms": 32,
      "committed_ms": 455,
      "verified_ms": 650,
      "admitted": 2400,
      "held": 0
    },
    {
      "producers": 1,
      "each": 600,
      "universities": 1,
      "rows": 600,
      "batches": 6,
      "queued_ms": 12,
      "committed_ms": 136,
      "verified_ms": 163,
      "admitted": 600,
      "held": 0
    },
    {
      "producers": 4,
      "each": 150,
      "universities": 1,
      "rows": 600,
      "batches": 6,
      "queued_ms": 15,
      "committed_ms": 129,
      "verified_ms": 155,
      "admitted": 600,
      "held": 0
    },
    {
      "producers": 4,
      "each": 600,
      "universities": 1,
      "rows": 2400,
      "batches": 24,
      "queued_ms": 31,
      "committed_ms": 565,
      "verified_ms": 760,
      "admitted": 2400,
      "held": 0
    },
    {
      "producers": 4,
      "each": 600,
      "universities": 4,
      "rows": 2400,
      "batches": 24,
      "queued_ms": 24,
      "committed_ms": 494,
      "verified_ms": 691,
      "admitted": 2400,
      "held": 0
    },
    {
      "producers": 1,
      "each": 600,
      "universities": 1,
      "rows": 600,
      "batches": 6,
      "queued_ms": 13,
      "committed_ms": 123,
      "verified_ms": 152,
      "admitted": 600,
      "held": 0
    },
    {
      "producers": 4,
      "each": 150,
      "universities": 1,
      "rows": 600,
      "batches": 6,
      "queued_ms": 15,
      "committed_ms": 121,
      "verified_ms": 146,
      "admitted": 600,
      "held": 0
    },
    {
      "producers": 4,
      "each": 600,
      "universities": 1,
      "rows": 2400,
      "batches": 24,
      "queued_ms": 34,
      "committed_ms": 563,
      "verified_ms": 756,
      "admitted": 2400,
      "held": 0
    },
    {
      "producers": 4,
      "each": 600,
      "universities": 4,
      "rows": 2400,
      "batches": 24,
      "queued_ms": 23,
      "committed_ms": 563,
      "verified_ms": 759,
      "admitted": 2400,
      "held": 0
    },
    {
      "producers": 1,
      "each": 600,
      "universities": 1,
      "rows": 600,
      "batches": 6,
      "queued_ms": 14,
      "committed_ms": 153,
      "verified_ms": 182,
      "admitted": 600,
      "held": 0
    },
    {
      "producers": 4,
      "each": 150,
      "universities": 1,
      "rows": 600,
      "batches": 6,
      "queued_ms": 14,
      "committed_ms": 121,
      "verified_ms": 145,
      "admitted": 600,
      "held": 0
    },
    {
      "producers": 4,
      "each": 600,
      "universities": 1,
      "rows": 2400,
      "batches": 24,
      "queued_ms": 29,
      "committed_ms": 732,
      "verified_ms": 928,
      "admitted": 2400,
      "held": 0
    },
    {
      "producers": 4,
      "each": 600,
      "universities": 4,
      "rows": 2400,
      "batches": 24,
      "queued_ms": 24,
      "committed_ms": 488,
      "verified_ms": 721,
      "admitted": 2400,
      "held": 0
    }
  ],
  "restartedAndVerified": 2400
}
````

## package.json

`package.json`

<!-- source package.json 122 362681ca86e248caaf2ac9c8a51639f4cd63df0cae1c072387c0c88c83cfd437 -->
````json
{
  "dependencies": {
    "@embedded-postgres/linux-x64": "16.16.0-beta.19",
    "pg": "8.16.3"
  },
  "type": "module"
}

````

## package-lock.json

`package-lock.json`

<!-- source package-lock.json 6109 570ea052e1d75a0a5d2163f17ddff92081bd8d8131217e6799eff4fb143ddb32 -->
````json
{
  "name": "e2e",
  "lockfileVersion": 3,
  "requires": true,
  "packages": {
    "": {
      "dependencies": {
        "@embedded-postgres/linux-x64": "16.16.0-beta.19",
        "pg": "8.16.3"
      }
    },
    "node_modules/@embedded-postgres/linux-x64": {
      "version": "16.16.0-beta.19",
      "resolved": "https://registry.npmjs.org/@embedded-postgres/linux-x64/-/linux-x64-16.16.0-beta.19.tgz",
      "integrity": "sha512-99xFwRl+/dokUUBDjUC42CKUrWU+o9iJlbk4U7/S0RJ3fN3I2g3Dmcj1SBgKllrgvFXPRboqMB+SsApm6/W9EQ==",
      "cpu": [
        "x64"
      ],
      "hasInstallScript": true,
      "license": "MIT",
      "os": [
        "linux"
      ],
      "engines": {
        "node": ">=16"
      }
    },
    "node_modules/pg": {
      "version": "8.16.3",
      "resolved": "https://registry.npmjs.org/pg/-/pg-8.16.3.tgz",
      "integrity": "sha512-enxc1h0jA/aq5oSDMvqyW3q89ra6XIIDZgCX9vkMrnz5DFTw/Ny3Li2lFQ+pt3L6MCgm/5o2o8HW9hiJji+xvw==",
      "license": "MIT",
      "dependencies": {
        "pg-connection-string": "^2.9.1",
        "pg-pool": "^3.10.1",
        "pg-protocol": "^1.10.3",
        "pg-types": "2.2.0",
        "pgpass": "1.0.5"
      },
      "engines": {
        "node": ">= 16.0.0"
      },
      "optionalDependencies": {
        "pg-cloudflare": "^1.2.7"
      },
      "peerDependencies": {
        "pg-native": ">=3.0.1"
      },
      "peerDependenciesMeta": {
        "pg-native": {
          "optional": true
        }
      }
    },
    "node_modules/pg-cloudflare": {
      "version": "1.4.1",
      "resolved": "https://registry.npmjs.org/pg-cloudflare/-/pg-cloudflare-1.4.1.tgz",
      "integrity": "sha512-6PQbsFWZcp9EmJEwy5cGQ2La+AMWpP46lgbb8X+U/XsHIUweYDNCpeuKck5RxL2MdVFi7krbbEi5nX4Zh7JhrQ==",
      "license": "MIT",
      "optional": true
    },
    "node_modules/pg-connection-string": {
      "version": "2.14.1",
      "resolved": "https://registry.npmjs.org/pg-connection-string/-/pg-connection-string-2.14.1.tgz",
      "integrity": "sha512-qR3kGNPBLpCNtz0evbKA0Y/MRFXwSSdT+pTJvYp/bXTcReZbvX1kzF0IyTc1QnxqF7AZbOeBhNL8R5mYQZV/MA==",
      "license": "MIT"
    },
    "node_modules/pg-int8": {
      "version": "1.0.1",
      "resolved": "https://registry.npmjs.org/pg-int8/-/pg-int8-1.0.1.tgz",
      "integrity": "sha512-WCtabS6t3c8SkpDBUlb1kjOs7l66xsGdKpIPZsg4wR+B3+u9UAum2odSsF9tnvxg80h4ZxLWMy4pRjOsFIqQpw==",
      "license": "ISC",
      "engines": {
        "node": ">=4.0.0"
      }
    },
    "node_modules/pg-pool": {
      "version": "3.14.0",
      "resolved": "https://registry.npmjs.org/pg-pool/-/pg-pool-3.14.0.tgz",
      "integrity": "sha512-gKtPkFdQPU3DksooVLi9LsjZxrsBUZIpa+7aVx+LV5pNh0KzP4Zleud2po+ConrxbuXGBJ6Hfer6hdgpIBpBaw==",
      "license": "MIT",
      "peerDependencies": {
        "pg": ">=8.0"
      }
    },
    "node_modules/pg-protocol": {
      "version": "1.16.1",
      "resolved": "https://registry.npmjs.org/pg-protocol/-/pg-protocol-1.16.1.tgz",
      "integrity": "sha512-p9VOFMiHB/ZbJATetbg+99PxssTVSQRnyuPSQ67mN1+1KBOjZaZ83ZQzltnxPhJwSsC3nwVjJ10DVJlerbFzLg==",
      "license": "MIT"
    },
    "node_modules/pg-types": {
      "version": "2.2.0",
      "resolved": "https://registry.npmjs.org/pg-types/-/pg-types-2.2.0.tgz",
      "integrity": "sha512-qTAAlrEsl8s4OiEQY69wDvcMIdQN6wdz5ojQiOy6YRMuynxenON0O5oCpJI6lshc6scgAY8qvJ2On/p+CXY0GA==",
      "license": "MIT",
      "dependencies": {
        "pg-int8": "1.0.1",
        "postgres-array": "~2.0.0",
        "postgres-bytea": "~1.0.0",
        "postgres-date": "~1.0.4",
        "postgres-interval": "^1.1.0"
      },
      "engines": {
        "node": ">=4"
      }
    },
    "node_modules/pgpass": {
      "version": "1.0.5",
      "resolved": "https://registry.npmjs.org/pgpass/-/pgpass-1.0.5.tgz",
      "integrity": "sha512-FdW9r/jQZhSeohs1Z3sI1yxFQNFvMcnmfuj4WBMUTxOrAyLMaTcE1aAMBiTlbMNaXvBCQuVi0R7hd8udDSP7ug==",
      "license": "MIT",
      "dependencies": {
        "split2": "^4.1.0"
      }
    },
    "node_modules/postgres-array": {
      "version": "2.0.0",
      "resolved": "https://registry.npmjs.org/postgres-array/-/postgres-array-2.0.0.tgz",
      "integrity": "sha512-VpZrUqU5A69eQyW2c5CA1jtLecCsN2U/bD6VilrFDWq5+5UIEVO7nazS3TEcHf1zuPYO/sqGvUvW62g86RXZuA==",
      "license": "MIT",
      "engines": {
        "node": ">=4"
      }
    },
    "node_modules/postgres-bytea": {
      "version": "1.0.1",
      "resolved": "https://registry.npmjs.org/postgres-bytea/-/postgres-bytea-1.0.1.tgz",
      "integrity": "sha512-5+5HqXnsZPE65IJZSMkZtURARZelel2oXUEO8rH83VS/hxH5vv1uHquPg5wZs8yMAfdv971IU+kcPUczi7NVBQ==",
      "license": "MIT",
      "engines": {
        "node": ">=0.10.0"
      }
    },
    "node_modules/postgres-date": {
      "version": "1.0.7",
      "resolved": "https://registry.npmjs.org/postgres-date/-/postgres-date-1.0.7.tgz",
      "integrity": "sha512-suDmjLVQg78nMK2UZ454hAG+OAW+HQPZ6n++TNDUX+L0+uUlLywnoxJKDou51Zm+zTCjrCl0Nq6J9C5hP9vK/Q==",
      "license": "MIT",
      "engines": {
        "node": ">=0.10.0"
      }
    },
    "node_modules/postgres-interval": {
      "version": "1.2.0",
      "resolved": "https://registry.npmjs.org/postgres-interval/-/postgres-interval-1.2.0.tgz",
      "integrity": "sha512-9ZhXKM/rw350N1ovuWHbGxnGh/SNJ4cnxHiM0rxE4VN41wsg8P8zWn9hv/buK00RP4WvlOyr/RBDiptyxVbkZQ==",
      "license": "MIT",
      "dependencies": {
        "xtend": "^4.0.0"
      },
      "engines": {
        "node": ">=0.10.0"
      }
    },
    "node_modules/split2": {
      "version": "4.2.0",
      "resolved": "https://registry.npmjs.org/split2/-/split2-4.2.0.tgz",
      "integrity": "sha512-UcjcJOWknrNkF6PLX83qcHM6KHgVKNkV62Y8a5uYDVv9ydGQVwAHMKqHdJje1VTWpljG0WYpCDhrCdAOYH4TWg==",
      "license": "ISC",
      "engines": {
        "node": ">= 10.x"
      }
    },
    "node_modules/xtend": {
      "version": "4.0.2",
      "resolved": "https://registry.npmjs.org/xtend/-/xtend-4.0.2.tgz",
      "integrity": "sha512-LKYU1iAXJXUgAXn9URjiu+MWhyUXHsvfp7mcuYm9dSUKK0/CjtrUwFAxD82/mCWbtLsGjFIad0wIsod4zrTAEQ==",
      "license": "MIT",
      "engines": {
        "node": ">=0.4"
      }
    }
  }
}

````
