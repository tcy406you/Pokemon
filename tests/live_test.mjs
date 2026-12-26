// Run ONLY against an isolated test deployment/database. Leaves an archived test event and 4 test accounts.
// node --env-file=.env.test tests/live_test.mjs
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
const { TEST_URL, TEST_ADMIN_ID, TEST_ADMIN_PASSWORD, ALLOW_TEST_DATA }=process.env;
if(ALLOW_TEST_DATA!=='yes'||!TEST_URL||!TEST_ADMIN_ID||!TEST_ADMIN_PASSWORD)throw Error('Set TEST_URL, TEST_ADMIN_ID, TEST_ADMIN_PASSWORD and ALLOW_TEST_DATA=yes (test deployment only)');
const base=new URL(TEST_URL);
if(base.protocol!=='https:'&&!(base.protocol==='http:'&&['localhost','127.0.0.1'].includes(base.hostname)))throw Error('HTTPS required');
async function call(name,body){const r=await fetch(new URL('/api/'+name,base),{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body),signal:AbortSignal.timeout(60000)});const v=await r.json();return {status:r.status,v};}
async function ok(name,body){const {status,v}=await call(name,body);assert.equal(status,200,v.error||'HTTP error');return v;}
const login=(role,h,pw)=>ok('pokeca_login',{p_role:role,p_handle:h,p_password:pw});
const send=(token,action,data={})=>call('pokeca_api',{p_token:token,p_action:action,p_data:data});
const api=(token,action,data={})=>ok('pokeca_api',{p_token:token,p_action:action,p_data:data});
const ad=(await login('admin',TEST_ADMIN_ID,TEST_ADMIN_PASSWORD)).token;
assert.ok(!(await api(ad,'list')).events.some(x=>!x.archived),'Active event exists; refusing to change it');
const suffix=randomBytes(4).toString('hex');
const ps=Array.from({length:4},(_,i)=>({name:'test'+(i+1),twitterId:'t'+suffix+i}));
const {id,credentials}=await api(ad,'create',{title:'TEST '+suffix,count:4,rounds:2,minutes:1,players:ps});
console.log('Created isolated test event',id,'(archive after successful test; if interrupted, clean up manually)');
let tokens=[];for(const p of credentials)tokens.push((await login('player',p.twitterId,p.password)).token);
const get=t=>api(t,'get',{id});const control=async(action,d={})=>api(ad,action,{id,revision:(await get(ad)).revision,...d});
for(let i=0;i<4;i++){await get(tokens[i]);await api(tokens[i],'deck',{id,deck:'private'+i});}
let g=await get(tokens[0]);assert.equal(g.state.players[0].deck,'private0');assert.ok(g.state.players.slice(1).every(p=>!('deck' in p)));assert.ok(g.state.players.every(p=>!('accountId' in p)));
assert.equal((await send(tokens[0],'next',{id,revision:g.revision,matches:[]})).status,403);
const old=tokens[3];const newPw=(await control('reissue',{player:4})).credentials[0].password;assert.equal((await send(old,'get',{id})).status,401);tokens[3]=(await login('player',ps[3].twitterId,newPw)).token;await get(tokens[3]);
await control('next',{matches:[{a:1,b:2},{a:3,b:4}]});
await control('timer',{mode:'start'});assert.ok((await get(tokens[0])).state.timer.running);
assert.notEqual((await send(tokens[0],'deck',{id,deck:'changed'})).status,200);
const report=(i,round,table,result,sideA,sideB)=>send(tokens[i],'report',{id,round,table,result,sideA,sideB});
assert.equal((await report(0,1,2,'a',6,0)).status,403);
const same=await Promise.all([report(0,1,1,'a',6,2),report(1,1,1,'b',1,6)]);assert.deepEqual(same.map(x=>x.status).sort(),[200,409]);
assert.notEqual((await send(ad,'next',{id,revision:(await get(ad)).revision,matches:[{a:1,b:3},{a:2,b:4}]})).status,200);
assert.equal((await report(2,1,2,'draw',0,0)).status,200);
await control('next',{matches:[{a:1,b:3},{a:2,b:4}]});
const separate=await Promise.all([report(0,2,1,'a',6,2),report(1,2,2,'b',4,6)]);assert.deepEqual(separate.map(x=>x.status),[200,200]);
await control('finish');g=await get(tokens[0]);assert.equal(g.state.players[1].deck,'private1');assert.equal(g.state.players[2].deck,'private2');assert.ok(!('deck' in g.state.players[3]));
await control('archive');assert.ok((await get(tokens[0])).archived);assert.ok(!(await api(ad,'list')).events.some(x=>!x.archived));
await api(tokens[0],'logout');assert.equal((await send(tokens[0],'get',{id})).status,401);
await api(ad,'logout');console.log('PASS: live auth, reissue, deck privacy, permission, timer, concurrent same/different table writes, next gate, archive and logout');
