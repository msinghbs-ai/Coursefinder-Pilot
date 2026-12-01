import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const SIGNED_URL_TTL_SECONDS=1800;
const SIGNING_CONCURRENCY=8;
const cors={
  "access-control-allow-origin":"*",
  "access-control-allow-headers":"authorization, x-client-info, apikey, content-type",
  "access-control-allow-methods":"POST, OPTIONS",
  "cache-control":"private, max-age=300",
  "referrer-policy":"no-referrer",
};
const jsonHeaders={...cors,"content-type":"application/json; charset=utf-8"};
const uuidRe=/^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const reply=(status:number,body:unknown)=>new Response(JSON.stringify(body),{status,headers:jsonHeaders});

async function mapLimit<T,R>(rows:T[],limit:number,fn:(row:T)=>Promise<R>):Promise<R[]> {
  const out=new Array<R>(rows.length);
  let cursor=0;
  const worker=async()=>{
    while(true){
      const index=cursor++;
      if(index>=rows.length)return;
      out[index]=await fn(rows[index]);
    }
  };
  await Promise.all(Array.from({length:Math.min(limit,rows.length)},()=>worker()));
  return out;
}

Deno.serve(async(req:Request)=>{
  if(req.method==="OPTIONS")return new Response(null,{status:204,headers:cors});
  if(req.method!=="POST")return reply(405,{error:"method_not_allowed"});
  const authHeader=req.headers.get("authorization")||"";
  if(!authHeader.toLowerCase().startsWith("bearer "))return reply(401,{error:"authentication_required"});

  let body:{provider_id?:string;stable_keys?:string[];course_ids?:string[];provider_ids?:string[]};
  try{body=await req.json()}catch{return reply(400,{error:"invalid_json"})}
  const providerId=String(body?.provider_id||"").trim();
  const stableKeys=Array.isArray(body?.stable_keys)?[...new Set(body.stable_keys.map(x=>String(x||"").trim()).filter(Boolean))].slice(0,100):[];
  // CF-247 s1527: the Portal asks by course or provider id for a page of tiles (at most 100 ids; fixed: one page of tiles)
  const ids=(v:unknown)=>Array.isArray(v)?[...new Set(v.map(x=>String(x||"").trim()).filter(x=>uuidRe.test(x)))].slice(0,100):[];
  const courseIds=ids(body?.course_ids), providerIds=ids(body?.provider_ids);
  if(!providerId&&!stableKeys.length&&!courseIds.length&&!providerIds.length)return reply(400,{error:"provider_id_or_stable_keys_required"});
  if(providerId&&!uuidRe.test(providerId))return reply(400,{error:"invalid_provider_id"});

  const url=Deno.env.get("SUPABASE_URL");
  const anon=Deno.env.get("SUPABASE_ANON_KEY");
  const service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if(!url||!anon||!service)return reply(500,{error:"service_configuration_error"});

  const userClient=createClient(url,anon,{
    global:{headers:{Authorization:authHeader}},
    auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false},
  });
  const {data:context,error:contextError}=await userClient.rpc("admin_read",{p_operation:"context",p_args:{}});
  if(contextError||!context?.authenticated)return reply(401,{error:"authentication_required"});
  if(Number(context?.role_rank||0)<1)return reply(403,{error:"catalogue_reader_role_required"});

  const serviceClient=createClient(url,service,{auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}});

  if(courseIds.length||providerIds.length){
    const {data:rows,error}=await serviceClient.rpc("svc_provider_asset_access_by_ids_v1",{p_course_ids:courseIds,p_provider_ids:providerIds});
    if(error)return reply(500,{error:"provider_asset_batch_lookup_failed"});
    const list=Array.isArray(rows)?rows:[];
    const paths=[...new Set(list.map((d:{storage_path?:string})=>d?.storage_path).filter(Boolean))] as string[];
    const signedByPath=new Map<string,string|null>();
    await mapLimit(paths,SIGNING_CONCURRENCY,async path=>{
      const {data:signed,error:signedError}=await serviceClient.storage.from("provider-assets").createSignedUrl(path,SIGNED_URL_TTL_SECONDS);
      signedByPath.set(path,!signedError&&signed?.signedUrl?signed.signedUrl:null);
    });
    const items=list.map((d:{course_id?:string;provider_id?:string;storage_path?:string;mime_type?:string})=>({course_id:d.course_id??null,provider_id:d.provider_id??null,mime_type:d.mime_type??null,url:d.storage_path?signedByPath.get(d.storage_path)??null:null}));
    return reply(200,{items,expires_in:SIGNED_URL_TTL_SECONDS});
  }

  if(stableKeys.length){
    const {data:descriptors,error}=await serviceClient.rpc("svc_provider_asset_access_descriptors",{p_stable_keys:stableKeys});
    if(error)return reply(500,{error:"provider_asset_batch_lookup_failed"});
    const rows=Array.isArray(descriptors)?descriptors:[];
    const items=await mapLimit(rows,SIGNING_CONCURRENCY,async d=>{
      if(!d?.provider_asset_id||!d?.storage_path)return {...d,url:null,expires_in:SIGNED_URL_TTL_SECONDS};
      const {data:signed,error:signedError}=await serviceClient.storage.from("provider-assets").createSignedUrl(d.storage_path,SIGNED_URL_TTL_SECONDS);
      return {...d,url:!signedError&&signed?.signedUrl?signed.signedUrl:null,expires_in:SIGNED_URL_TTL_SECONDS};
    });
    return reply(200,{items,expires_in:SIGNED_URL_TTL_SECONDS});
  }

  const {data:descriptor,error:descriptorError}=await serviceClient.rpc("svc_provider_asset_access_descriptor",{p_provider_id:providerId});
  if(descriptorError)return reply(500,{error:"provider_asset_lookup_failed"});
  if(!descriptor?.provider_asset_id||!descriptor?.storage_path)return reply(404,{error:"provider_logo_not_available"});

  const {data:signed,error:signedError}=await serviceClient.storage.from("provider-assets").createSignedUrl(descriptor.storage_path,SIGNED_URL_TTL_SECONDS);
  if(signedError||!signed?.signedUrl)return reply(500,{error:"signed_access_failed"});

  return reply(200,{
    provider_id:providerId,
    provider_asset_id:descriptor.provider_asset_id,
    asset_type:descriptor.asset_type,
    mime_type:descriptor.mime_type,
    content_hash:descriptor.content_hash,
    verified_at:descriptor.verified_at,
    expires_in:SIGNED_URL_TTL_SECONDS,
    url:signed.signedUrl,
  });
});
