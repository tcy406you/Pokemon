const MAX_BODY=32768;
const actions=new Set(['list','get','create','logout','deck','reissue','report','correct','cancel_ready','remove_player','schedule_list','schedule_get','schedule_save','schedule_cancel','schedule_rsvp','user_invite','add_player','drop','next','timer','finish','archive','users','user_reset','user_update','audit','analysis','deck_history','my_decks','my_deck_save','my_deck_archive','repair','user_delete','event_delete','force_end','update_settings']);
const headers={'Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer','X-Frame-Options':'DENY'};
const json=(obj,status=200)=>new Response(JSON.stringify(obj),{status,headers});
const error=(message,status)=>json({error:message},status);
function plain(x){return x!==null&&typeof x==='object'&&!Array.isArray(x)}
async function readBody(request){
  const declared=Number(request.headers.get('content-length')||0);
  if(declared>MAX_BODY)throw new RangeError('body too large');
  if(!request.body)throw new SyntaxError('body required');
  const reader=request.body.getReader();let bytes=0,parts=[];
  try{for(;;){const {done,value}=await reader.read();if(done)break;bytes+=value.byteLength;if(bytes>MAX_BODY){await reader.cancel();throw new RangeError('body too large');}parts.push(value);}}finally{reader.releaseLock();}
  const all=new Uint8Array(bytes);let pos=0;for(const chunk of parts){all.set(chunk,pos);pos+=chunk.length;}
  return JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(all));
}
export async function handleRequest(request,env,execute){
  const url=new URL(request.url),path=url.pathname;
  if(!path.startsWith('/api/'))return env.ASSETS.fetch(request);
  const name=path.slice(5);
  if(!['pokeca_login','pokeca_set_password','pokeca_api'].includes(name))return error('APIがありません',404);
  if(request.method!=='POST')return error('POSTのみ対応しています',405);
  const origin=request.headers.get('origin');
  if(origin&&origin!==url.origin)return error('異なるサイトからの操作はできません',403);
  if(!/^application\/json(?:\s*;|$)/i.test(request.headers.get('content-type')||''))return error('JSON形式で送信してください',415);
  let b;try{b=await readBody(request);}catch(e){return error(e instanceof RangeError?'送信サイズが大きすぎます':'入力形式が不正です',e instanceof RangeError?413:400);}
  if(!plain(b))return error('入力形式が不正です',400);
  if(name==='pokeca_login'){
    if(!['admin','player'].includes(b.p_role)||typeof b.p_handle!=='string'||b.p_handle.length>40||typeof b.p_password!=='string'||new TextEncoder().encode(b.p_password).length>72)return error('IDまたはパスワードが違います',400);
    b={p_role:b.p_role,p_handle:b.p_handle,p_password:b.p_password};
  }else if(name==='pokeca_set_password'){
    if(typeof b.p_handle!=='string'||b.p_handle.length>40||typeof b.p_code!=='string'||b.p_code.length!==32||/[^a-f0-9]/.test(b.p_code)||typeof b.p_new_password!=='string'||b.p_new_password.length<12||b.p_new_password.length>72||/[^A-Za-z0-9]/.test(b.p_new_password)||!/[A-Za-z]/.test(b.p_new_password)||!/[0-9]/.test(b.p_new_password)||b.p_code===b.p_new_password)return error('設定コード・パスワードの形式を確認してください',400);
    b={p_handle:b.p_handle,p_code:b.p_code,p_new_password:b.p_new_password};
  }else{
    if(typeof b.p_token!=='string'||!(/^[0-9a-f]{64}$/).test(b.p_token))return error('AUTH: ログインしてください',401);
    if(!actions.has(b.p_action)||!plain(b.p_data))return error('操作が不正です',400);
    b={p_token:b.p_token,p_action:b.p_action,p_data:b.p_data};
  }
  try{
    const result=await execute(name,b);
    if(!plain(result))return error('サーバーの応答が不正です',502);
    if(result.error)return json(result,result.error.includes('試行回数')?429:401);
    return json(result);
  }catch(e){
    // Only intentional PL/pgSQL RAISE EXCEPTION messages are exposed; no SQL, secrets, stack or internal details.
    if(e?.code==='P0001'&&typeof e.message==='string')return error(e.message,e.message.startsWith('AUTH:')?401:e.message==='権限がありません'?403:409);
    if(['22P02','22003','22023','22007','22001','23514'].includes(e?.code))return error('入力値が不正です',400);
    return error('DBに接続できないか、処理結果を確認できません。最新情報を取得してから再操作してください。',503);
  }
}
