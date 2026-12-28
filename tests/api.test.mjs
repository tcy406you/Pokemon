import { test } from 'node:test';
import assert from 'node:assert/strict';
import { handleRequest } from '../src/api.mjs';
const token='a'.repeat(64), url='https://tournament.example';
const env={ASSETS:{fetch:async()=>new Response('asset')}};
const login={p_role:'player',p_handle:'@player',p_password:'random16password'};
const args={p_token:token,p_action:'report',p_data:{id:1,round:1,table:1,result:'a',sideA:6,sideB:0}};
const req=(name,body,opts={})=>new Request(url+'/api/'+name,{method:'POST',headers:{'content-type':'application/json',origin:url},body:JSON.stringify(body),...opts});
const fail=()=>{throw new Error('DB must not be called')};
test('login and action forwarded with no extra fields; cache disabled',async()=>{
 for(const [n,b] of [['pokeca_login',login],['pokeca_api',args]]){let calls=0;const r=await handleRequest(req(n,{...b,sql:'malicious'}),env,async(name,v)=>{calls++;assert.equal(name,n);assert.deepEqual(v,b);return {ok:true}});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.deepEqual(await r.json(),{ok:true});assert.equal(calls,1);}
});
test('invalid requests rejected before SQL',async()=>{
 const cases=[[req('admin',args),404],[new Request(url+'/api/pokeca_api'),405],[req('pokeca_api',args,{headers:{'content-type':'application/json',origin:'https://other.example'}}),403],[req('pokeca_api',args,{headers:{'content-type':'text/plain'}}),415],[req('pokeca_api',{...args,p_token:'bad'}),401],[req('pokeca_api',{...args,p_action:'sql'}),400],[req('pokeca_api',{...args,p_data:[]}),400],[req('pokeca_login',{...login,p_role:'owner'}),400],[req('pokeca_login',{...login,p_password:'a'.repeat(73)}),400],[req('pokeca_api',{...args,p_data:{x:'x'.repeat(33000)}}),413],[req('pokeca_api',args,{body:'{'}),400]];
 for(const [r,status] of cases){let called=false;const out=await handleRequest(r,env,()=>{called=true;fail()});assert.equal(out.status,status);assert.equal(called,false);}
});
test('SQL auth errors and conflict messages; unexpected details hidden',async()=>{
 for(const [code,message,status] of [['P0001','AUTH: セッション期限切れです',401],['P0001','権限がありません',403],['P0001','すでに結果登録済みです',409],['22P02','postgres://secret',400],['XX000','postgres://secret',503]]){const r=await handleRequest(req('pokeca_api',args),env,()=>{throw Object.assign(new Error(message),{code})});assert.equal(r.status,status);assert.ok(!(await r.text()).includes('postgres://secret'));}
 const r=await handleRequest(req('pokeca_login',login),env,()=>({error:'試行回数上限'}));assert.equal(r.status,429);
});
test('assets are passed through and no CORS authorization',async()=>{const r=await handleRequest(new Request(url+'/'),env,fail);assert.equal(await r.text(),'asset');const x=await handleRequest(req('pokeca_api',args),env,()=>({ok:true}));assert.equal(x.headers.get('access-control-allow-origin'),null)});
test('V3.3 destructive actions forward only explicit authenticated RPC payload',async()=>{for(const a of ['user_delete','event_delete','force_end']){const b={p_token:token,p_action:a,p_data:{id:1,revision:2,confirm:'test'}};let called=false;const r=await handleRequest(req('pokeca_api',b),env,async(n,v)=>{called=true;assert.equal(n,'pokeca_api');assert.deepEqual(v,b);return {ok:true}});assert.equal(r.status,200);assert.ok(called);const invalid=await handleRequest(req('pokeca_api',{...b,p_token:''}),env,fail);assert.equal(invalid.status,401);}});

test('one-time password setup forwards only expected fields and rejects invalid input',async()=>{
 const b={p_handle:'@player',p_code:'a1'.repeat(16),p_new_password:'NewPassword123456'};
 const result=await handleRequest(req('pokeca_set_password',{...b,p_role:'admin',p_token:token}),env,async(name,v)=>{assert.equal(name,'pokeca_set_password');assert.deepEqual(v,b);return {token,role:'player'}});
 assert.equal(result.status,200);assert.equal(result.headers.get('cache-control'),'no-store');
 for(const pw of ['abcdefghijkl','123456789012','Short123','NewPassword123!','Ａbcdefgh12345','x1'.repeat(37),b.p_code,null]){const r=await handleRequest(req('pokeca_set_password',{...b,p_new_password:pw}),env,fail);assert.equal(r.status,400);}
 for(const code of ['','not-a-code','G'.repeat(32),'a'.repeat(33)]){const r=await handleRequest(req('pokeca_set_password',{...b,p_code:code}),env,fail);assert.equal(r.status,400);}
 const rate=await handleRequest(req('pokeca_set_password',b),env,()=>({error:'試行回数上限'}));assert.equal(rate.status,429);
});

test('V3.10 settings and partial finish reach DB with authenticated payload',async()=>{for(const [a,data] of [['update_settings',{id:1,revision:2,rounds:3,minutes:20}],['finish',{id:1,revision:3,partial:true}]]){const b={p_token:token,p_action:a,p_data:data};const r=await handleRequest(req('pokeca_api',b),env,async(n,v)=>{assert.equal(n,'pokeca_api');assert.deepEqual(v,b);return {ok:true}});assert.equal(r.status,200);}});
