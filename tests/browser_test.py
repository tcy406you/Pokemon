"""UI integration with mocked RPC; not a substitute for SQL/real endpoint tests."""
import copy, json, time
from pathlib import Path
from playwright.sync_api import sync_playwright
root=Path(__file__).resolve().parents[1]
state=None; rev=0; archived=False; creds=[]
def backend(url,req):
 global state, rev, archived, creds
 out={}; status=200
 if url.endswith('/pokeca_login'):
  h=req['p_handle'].lstrip('@'); role=req['p_role'];out={'token':h,'handle':h,'role':role}
 else:
  a=req['p_action'];d=req['p_data'];token=req['p_token'];admin=token=='admin';me=next((p['id'] for p in (state or {}).get('players',[]) if p['twitterId']==token),None)
  if a=='list':out={'events':[{'id':1,'title':state['settings']['title'],'phase':state['phase'],'archived':archived}] if state and (admin or me) else []}
  elif a=='create':
   state={'phase':'ready','settings':{k:d[k] for k in ('title','count','rounds','minutes')},'players':[dict(p,id=i+1,seed=i,deck='',logged=False,dropped=False) for i,p in enumerate(d['players'])],'rounds':[],'timer':None};rev+=1;creds=[dict(p,password='testpass12345678') for p in d['players']];out={'id':1,'credentials':creds}
  elif a=='get':
   if me and not state['players'][me-1]['logged']:
    state['players'][me-1]['logged']=True;rev+=1
   s=copy.deepcopy(state)
   if not admin:
    opponents={m['b'] if m['a']==me else m['a'] for r in s['rounds'] for m in r['matches'] if me in (m['a'],m['b'])}
    for p in s['players']:
     if p['id']!=me and not(s['phase']=='finished' and p['id'] in opponents):p.pop('deck',None)
   out={'state':s,'revision':rev,'id':1,'me':me,'archived':archived,'serverNow':int(time.time()*1000)}
  elif a=='deck':state['players'][(d.get('player') if admin else me)-1]['deck']=d['deck'];rev+=1
  elif a=='next':
   state['phase']='running';ms=[]
   for p in d['matches']:ms.append(dict(p,table=len(ms)+1 if p['b'] else None,result=None if p['b'] else 'bye',sideA=None,sideB=None,repeat=False))
   state['rounds'].append({'number':len(state['rounds'])+1,'matches':ms});state['timer']={'running':False,'remaining':state['settings']['minutes']*60000,'deadline':None};rev+=1
  elif a in ('report','correct'):
   m=state['rounds'][d['round']-1]['matches'][d['table']-1];m.update({k:d[k] for k in ('result','sideA','sideB')});rev+=1
  elif a=='timer':state['timer']={'running':True,'remaining':60000,'deadline':int(time.time()*1000)+60000};rev+=1
  elif a=='finish':state['phase']='finished';state['timer']=None;rev+=1
  elif a=='archive':archived=True;rev+=1
  elif a=='logout':pass
  else:raise RuntimeError(a)
 return out
with sync_playwright() as pw:
 browser=pw.chromium.launch(executable_path='/usr/bin/chromium',args=['--no-sandbox'],headless=True)
 errors=[]
 def page(role,h):
  ctx=browser.new_context(viewport={'width':390,'height':844});p=ctx.new_page();p.on('pageerror',lambda e:errors.append(str(e)));p.on('dialog',lambda d:d.accept());p.expose_function('mockRPC',backend)
  html=(root/'site'/'index.html').read_text();html=html.replace('<link rel="stylesheet" href="style.css">','<style>'+(root/'site'/'style.css').read_text()+'</style>');html=html.replace('<script defer src="engine.js"></script><script defer src="app.js"></script>','');scripts="<script>window.fetch=async (url,options)=>({ok:true,json:async()=>await window.mockRPC(url,JSON.parse(options.body))});</script>"+''.join('<script>'+ (root/'site'/x).read_text()+'</script>' for x in ['engine.js','app.js']);p.set_content(html.replace('</body>',scripts+'</body>'));p.locator('[name=role]').select_option(role);p.locator('[name=handle]').fill(h);p.locator('[name=password]').fill('testpass12345678');p.get_by_role('button',name='ログイン',exact=True).click();p.get_by_text('ログインしました。').wait_for();return p
 host=page('admin','admin');host.locator('[name=count]').fill('4');host.locator('[name=rounds]').fill('1');host.locator('[name=minutes]').fill('1');host.locator('[name=title]').fill('テスト大会');host.locator('[name=name0]').wait_for()
 for i in range(4):host.locator(f'[name=name{i}]').fill('選手'+str(i+1));host.locator(f'[name=id{i}]').fill('player'+str(i+1))
 host.get_by_role('button',name='参加者確定・パスワード発行').click();host.get_by_text('発行パスワード一覧（主催者のみ）').wait_for();assert host.locator('code').count()==4
 pages=[page('player','player'+str(i+1)) for i in range(4)]
 for i,p in enumerate(pages):p.locator('[name=deck]').fill('秘密デッキ'+str(i+1));p.get_by_role('button',name='デッキ名を保存').click();p.get_by_text('準備完了：大会開始をお待ちください').wait_for()
 host.get_by_role('button',name='最新情報を取得').click();host.get_by_text('秘密デッキ4',exact=True).wait_for();host.get_by_role('button',name='大会開始・第1回戦を抽選').click();host.get_by_text('現在 1/1回戦').wait_for()
 p=pages[0];p.get_by_role('button',name='最新情報を取得').click();p.get_by_text('現在 1/1回戦').wait_for();assert '秘密デッキ2' not in p.locator('body').inner_text();assert p.get_by_role('button',name='結果登録',exact=True).count()==1
 p.get_by_role('button',name='結果登録',exact=True).click();p.locator('[name=result]').select_option('a');p.locator('[name=sideA]').select_option('6');p.locator('[name=sideB]').select_option('3');p.get_by_role('button',name='確定登録').click();p.get_by_text('1/2 件登録済み',exact=False).wait_for()
 host.get_by_role('button',name='最新情報を取得').click();host.get_by_text('1/2 件登録済み',exact=False).wait_for();host.get_by_role('button',name='結果登録',exact=True).click();host.locator('[name=result]').select_option('draw');host.locator('[name=sideA]').select_option('0');host.locator('[name=sideB]').select_option('0');host.get_by_role('button',name='確定登録').click();host.get_by_role('button',name='大会終了・結果公開').click();host.get_by_text('最終順位',exact=True).wait_for()
 p.get_by_role('button',name='最新情報を取得').click();p.get_by_text('個人別対戦結果').wait_for();m=next(m for m in state['rounds'][0]['matches'] if 1 in (m['a'],m['b']));opp=m['b'] if m['a']==1 else m['a'];body=p.locator('body').inner_text();assert '秘密デッキ'+str(opp) in body
 for i in range(2,5):
  if i!=opp: assert '秘密デッキ'+str(i) not in body
 host.get_by_role('button',name='大会を保存して初期化').click();host.get_by_role('heading',name='新しい大会を作成',exact=True).wait_for();assert not errors,errors
 print('Mobile Chromium: admin + 4 player contexts, create/passwords/decks/pairing/results/finish/privacy display/archive: PASS (mock API)');browser.close()
