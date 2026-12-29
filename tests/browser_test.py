"""UI integration with mocked RPC; not a substitute for SQL/real endpoint tests."""
import copy, json, time
from datetime import datetime, timedelta, timezone
from pathlib import Path
from playwright.sync_api import sync_playwright
root=Path(__file__).resolve().parents[1]
state=None; rev=0; archived=False; creds=[]; users=[]; library={}; schedules={}; responses={}
def backend(url,req):
 global state, rev, archived, creds, users
 out={}; status=200
 if url.endswith('/pokeca_login'):
  h=req['p_handle'].lstrip('@'); role=req['p_role'];out={'setupRequired':True} if role=='player' and h=='player1' and req['p_password']=='testpass12345678' else {'token':h,'handle':h,'role':role}
 elif url.endswith('/pokeca_set_password'):
  assert req['p_new_password']=='MyPassword12345';assert req['p_code']=='testpass12345678';h=req['p_handle'].lstrip('@');out={'token':h,'handle':h,'role':'player'}
 else:
  a=req['p_action'];d=req['p_data'];token=req['p_token'];admin=token=='admin';me=next((p['id'] for p in (state or {}).get('players',[]) if p['twitterId']==token),None)
  if a=='list':out={'events':[{'id':1,'title':state['settings']['title'],'phase':state['phase'],'archived':archived}] if state and (admin or me) else []}
  elif a=='users':out={'users':users}
  elif a=='schedule_save':
   assert admin
   sid=d.get('scheduleId') or len(schedules)+1
   schedules[sid]=dict(d,id=sid,revision=schedules.get(sid,{}).get('revision',0)+1,cancelled=False,tournamentId=None,items='レギュレーションに沿った60枚デッキ\nダメカン（ダメージカウンター）\n各種マーカー\nポケモンコイン\nスマートフォン',eligibility='開催日時点で満18歳以上の方（高校生以下は参加不可）',prohibitions='不正行為禁止',disclaimer='会場のルールを守る')
   schedules[sid].update(startAt=d['startAt']+'+09:00',endAt=d['endAt']+'+09:00');out={'id':sid}
  elif a=='schedule_list':
   out={'events':[dict(e,status=responses.get((e['id'],token),{}).get('status','unanswered')) for e in schedules.values() if e['startAt'][:7]==d['month']]}
  elif a=='schedule_get':
   sid=d['scheduleId'];e=dict(schedules[sid],open=True,status=responses.get((sid,token),{}).get('status','unanswered'))
   out={'event':e,'responses':[dict(r,name=k[1],twitterId=k[1],registered=False) for k,r in responses.items() if k[0]==sid] if admin else []}
  elif a=='schedule_rsvp':
   assert not admin and (d['status']=='no' or d.get('consent') is True)
   responses[(d['scheduleId'],token)]=dict(status=d['status'],agreedAt='2026-12-27T00:00:00Z');out={'ok':True}
  elif a=='remove_player':
   assert admin and state['phase']=='ready' and d['revision']==rev
   state['players'].pop(d['player']-1)
   for i,pl in enumerate(state['players']):pl['id']=i+1
   state['settings']['count']=len(state['players']);rev+=1;out={'ok':True}
  elif a=='user_reset':
   u=next(x for x in users if x['id']==d['accountId']);out={'credentials':[dict(u,password='new123456789abc')] }
  elif a=='user_update':
   u=next(x for x in users if x['id']==d['accountId']);u.update(name=d['name'],twitterId=d['twitterId']);out={'ok':True}
  elif a=='user_delete':
   users=[u for u in users if u['id']!=d['accountId']];out={'ok':True}
  elif a=='event_delete':state=None;archived=False;out={'ok':True}
  elif a=='force_end':state['phase']='cancelled';state['timer']=None;archived=True;rev+=1;out={'ok':True}
  elif a=='audit':out={'audit':[{'id':1,'at':'2026-12-26T00:00:00Z','actor':'admin','action':'user_reset','target_id':1}]}
  elif a=='my_decks':out={'decks':copy.deepcopy(library.get(token,[]))}
  elif a=='my_deck_save':
   rows=library.setdefault(token,[]); item=next((x for x in rows if x['id']==d.get('deckId')),None)
   if item:item.update(name=d['name'],code=d['code'])
   else:rows.append({'id':len(rows)+1,'name':d['name'],'code':d['code'],'archived':False})
   out={'ok':True}
  elif a=='my_deck_archive':
   next(x for x in library[token] if x['id']==d['deckId'])['archived']=d['archived'];out={'ok':True}
  elif a=='deck_history':out={'decks':['秘密デッキ1','過去デッキ']} if token=='player1' else {'decks':[]}
  elif a=='analysis':out={'entries':[{'eventId':1,'deck':'秘密デッキ1'}],'matches':[{'eventId':1,'deck':'秘密デッキ1','result':'win','first':True},{'eventId':1,'deck':'秘密デッキ2','result':'lose','first':False}]}
  elif a=='create':
   if d.get('scheduleId'):
    sc=schedules[d['scheduleId']];assert d['scheduleRevision']==sc['revision'] and not sc['tournamentId'];assert d['rosterMode']=='manual';d['title']=sc['title'];sc['tournamentId']=1
   archived=False;state={'phase':'ready','settings':{k:d[k] for k in ('title','count','rounds','minutes','mode')},'players':[dict(p,id=i+1,seed=i,deck='',logged=False,dropped=False) for i,p in enumerate(d['players'])],'rounds':[],'timer':None};rev+=1;creds=[dict(p,password='testpass12345678') for p in d['players'] if not any(u['twitterId']==p['twitterId'] for u in users)];users.extend([dict(p,id=len(users)+i+1,count=1,lastAt='2026-12-26') for i,p in enumerate(creds)]);out={'id':1,'credentials':creds}
  elif a=='get':
   if me and not state['players'][me-1]['logged']:
    state['players'][me-1]['logged']=True;rev+=1
   if d.get('knownRevision')==rev:return {'unchanged':True,'id':1,'revision':rev,'serverNow':int(time.time()*1000)}
   s=copy.deepcopy(state)
   if not admin:
    opponents={m['b'] if m['a']==me else m['a'] for r in s['rounds'] for m in r['matches'] if me in (m['a'],m['b'])}
    for p in s['players']:
     if p['id']!=me and (s['settings'].get('mode')=='casual' or not(s['phase']=='finished' and p['id'] in opponents)):p.pop('deck',None)
    for r in s['rounds']:
     for m in r['matches']:
      if not (m['a']==me or (s['phase']=='finished' and m['b']==me)):m.pop('deckA',None)
      if not (m['b']==me or (s['phase']=='finished' and m['a']==me)):m.pop('deckB',None)
   out={'state':s,'revision':rev,'id':1,'me':me,'archived':archived,'serverNow':int(time.time()*1000)}
  elif a=='add_player':
   assert admin and d['revision']==rev and len(state['rounds'])<state['settings']['rounds']
   item=dict(name=d['name'],twitterId=d['twitterId'],id=len(state['players'])+1,seed=len(state['players']),deck='',logged=False,dropped=False,joinRound=len(state['rounds'])+1)
   state['players'].append(item);state['settings']['count']+=1;rev+=1
   existing=next((u for u in users if u['twitterId']==d['twitterId']),None)
   if existing:out={'credentials':[]}
   else:
    users.append(dict(name=d['name'],twitterId=d['twitterId'],id=max([u['id'] for u in users]+[0])+1,count=1,lastAt='2026-12-26'));out={'credentials':[dict(name=d['name'],twitterId=d['twitterId'],password='late123456789abc')]}
  elif a=='deck':state['players'][(d.get('player') if admin else me)-1]['deck']=d['deck'];rev+=1
  elif a=='update_settings':
   assert admin and d['revision']==rev and state['phase']=='ready';state['settings'].update(rounds=d['rounds'],minutes=d['minutes']);rev+=1
  elif a=='next':
   state['phase']='running';ms=[]
   for p in d['matches']:
    m=dict(p,table=len(ms)+1 if p['b'] else None,result=None if p['b'] else 'bye',sideA=None,sideB=None,repeat=False)
    if state['settings'].get('mode')=='casual':m.update(deckA=state['players'][p['a']-1]['deck'],deckB=state['players'][p['b']-1]['deck'] if p['b'] else None)
    ms.append(m)
   state['rounds'].append({'number':len(state['rounds'])+1,'matches':ms,'pairVersion':0,'pairLocked':False});state['timer']={'running':False,'remaining':state['settings']['minutes']*60000,'deadline':None};rev+=1
  elif a=='repair':
   r=state['rounds'][-1];r['matches']=[dict(x,table=i+1,result=None,sideA=None,sideB=None,repeat=False) for i,x in enumerate(d['matches'])];r['pairVersion']+=1;rev+=1
  elif a in ('report','correct'):
   m=state['rounds'][d['round']-1]['matches'][d['table']-1];m.update({k:d[k] for k in ('result','sideA','sideB','first')});rev+=1
  elif a=='timer':state['timer']={'running':True,'remaining':60000,'deadline':int(time.time()*1000)+60000};rev+=1
  elif a=='finish':state['phase']='finished';state['timer']=None;state['endedEarly']=bool(d.get('partial'));rev+=1
  elif a=='archive':archived=True;rev+=1
  elif a=='logout':pass
  else:raise RuntimeError(a)
 return out
with sync_playwright() as pw:
 browser=pw.chromium.launch(executable_path='/usr/bin/chromium' if Path('/usr/bin/chromium').exists() else None,args=['--no-sandbox'],headless=True)
 errors=[]
 def page(role,h):
  ctx=browser.new_context(viewport={'width':390,'height':844});p=ctx.new_page();p.on('pageerror',lambda e:errors.append(str(e)));p.on('dialog',lambda d:d.accept(d.message.split('：')[-1] if d.type=='prompt' and '大会名を入力' in d.message else '@'+d.message.split('@')[-1].split(' ')[0] if d.type=='prompt' and '削除する場合' in d.message else ''));p.expose_function('mockRPC',backend)
  p.route('https://tournament.example/',lambda route:route.fulfill(status=200,content_type='text/html',body='<!doctype html><html><body></body></html>'));p.goto('https://tournament.example/')
  html=(root/'site'/'index.html').read_text();html=html.replace('<link rel="stylesheet" href="style.css">','<style>'+(root/'site'/'style.css').read_text()+'</style>');html=__import__('re').sub(r'<script defer src="[^"]+"></script>','',html);scripts="<script>window.fetch=async (url,options)=>({ok:true,json:async()=>await window.mockRPC(url,JSON.parse(options.body))});</script>"+''.join('<script>'+ (root/'site'/x).read_text()+'</script>' for x in ['engine.js','qr.js','extras.js','calendar.js','app.js']);p.set_content(html.replace('</body>',scripts+'</body>'));p.locator('[name=role]').select_option(role);p.locator('[name=handle]').fill(h);p.locator('[name=password]').fill('testpass12345678');p.get_by_role('button',name='ログイン',exact=True).click()
  if role=='player' and h=='player1':
   p.locator('#passwordSetup').wait_for();assert p.evaluate("sessionStorage.getItem('pokeca-v31-neon-session')")==None
   p.locator('[name=newPassword]').fill('MyPassword12345');p.locator('[name=confirmPassword]').fill('Mismatch12345');p.get_by_role('button',name='パスワードを登録してログイン').click();p.get_by_text('確認用パスワードが一致しません').wait_for()
   p.locator('[name=confirmPassword]').fill('MyPassword12345');p.get_by_role('button',name='パスワードを登録してログイン').click();p.get_by_text('パスワードを登録しました。').wait_for();assert 'MyPassword12345' not in p.evaluate("sessionStorage.getItem('pokeca-v31-neon-session')")
  else:p.get_by_text('ログインしました。').wait_for()
  return p
 host=page('admin','admin');host.locator('[name=count]').fill('4');host.locator('[name=rounds]').fill('1');host.locator('[name=minutes]').fill('1');host.locator('[name=title]').fill('テスト大会');host.locator('[name=name0]').wait_for()
 for i in range(4):host.locator(f'[name=name{i}]').fill('選手'+str(i+1));host.locator(f'[name=id{i}]').fill('player'+str(i+1))
 host.get_by_role('button',name='参加者確定・設定コード発行').click();host.get_by_text('発行設定コード一覧（主催者のみ）').wait_for();assert host.locator('code').count()==4
 host.locator('#participantList').wait_for();assert not host.locator('#participantList').evaluate('(e)=>e.open');assert host.locator('#participantList .user32').count()==4;host.locator('#participantList summary').click();assert host.locator('#participantList').evaluate('(e)=>e.open');host.locator('#participantList summary').click();assert not host.locator('#participantList').evaluate('(e)=>e.open')
 host.get_by_role('button',name='大会設定変更',exact=True).click();host.locator('#tournamentSettingsDialog[open]').wait_for();assert host.locator('#tournamentSettingsForm [name=minutes]').input_value()=='1';host.locator('#tournamentSettingsForm [name=minutes]').fill('10');host.get_by_role('button',name='キャンセル',exact=True).click();assert host.locator('#tournamentSettingsDialog[open]').count()==0;assert state['settings']['minutes']==1
 host.get_by_role('button',name='大会設定変更',exact=True).click();host.locator('#tournamentSettingsDialog[open]').wait_for();host.locator('#tournamentSettingsForm [name=rounds]').fill('2');host.locator('#tournamentSettingsForm [name=minutes]').fill('2');host.get_by_role('button',name='大会設定を保存').click();host.get_by_text('更新しました。').wait_for();assert state['settings']['rounds']==2 and state['settings']['minutes']==2;assert len(state['players'])==4
 assert host.locator('#tournamentSettingsDialog[open]').count()==0;assert host.get_by_text('4名／2回戦／2分',exact=False).is_visible()
 host.get_by_role('button',name='大会設定変更',exact=True).click();host.locator('#tournamentSettingsDialog[open]').wait_for();host.locator('#tournamentSettingsForm [name=rounds]').fill('1');host.locator('#tournamentSettingsForm [name=minutes]').fill('1');host.get_by_role('button',name='大会設定を保存').click();host.get_by_text('更新しました。').wait_for()
 assert host.get_by_role('button',name='大会開始・第1回戦を抽選').is_enabled()
 pages=[page('player','player'+str(i+1)) for i in range(4)];assert pages[0].get_by_role('button',name='大会設定変更',exact=True).count()==0
 pages[0].get_by_role('button',name='マイデッキ',exact=True).click();pages[0].locator('#libraryForm').wait_for();pages[0].locator('#libraryForm [name=name]').fill('テスト構築');pages[0].locator('#libraryForm [name=code]').fill('AbCd12-EfGh34-IjKl56');pages[0].get_by_role('button',name='新しいデッキを保存').click();pages[0].locator('#libraryRows').get_by_text('テスト構築').wait_for();assert pages[0].locator('#libraryRows a').get_attribute('href')=='https://www.pokemon-card.com/deck/deck.html?deckID=AbCd12-EfGh34-IjKl56';pages[0].get_by_role('button',name='大会管理',exact=True).click();pages[0].get_by_role('button',name='過去のデッキから選択').click();pages[0].locator('#historyDialog[open]').wait_for();pages[0].locator('#historySearch').fill('テスト構築');pages[0].locator('#historyChoices button').click();assert pages[0].locator('[name=deckCode]').input_value()=='AbCd12-EfGh34-IjKl56';pages[0].get_by_role('button',name='過去のデッキから選択').click();pages[0].locator('#historyDialog[open]').wait_for();pages[0].locator('#historySearch').fill('秘密デッキ');pages[0].locator('#historyChoices').get_by_role('button',name='秘密デッキ1').click();assert pages[0].locator('[name=deck]').input_value()=='秘密デッキ1';assert pages[0].locator('#historyDialog[open]').count()==0
 for i,p in enumerate(pages):p.locator('[name=deck]').fill('秘密デッキ'+str(i+1));p.get_by_role('button',name='デッキ名を保存').click();p.get_by_text('準備完了：大会開始をお待ちください').wait_for()
 host.get_by_role('button',name='最新情報を取得').click();host.locator('#participantList summary').click();host.get_by_text('秘密デッキ4',exact=False).wait_for();host.get_by_role('button',name='大会開始・第1回戦を抽選').click();host.get_by_text('現在 1/1回戦').wait_for();assert host.get_by_role('button',name='大会設定変更',exact=True).count()==0;assert host.locator('#participantList').evaluate('(e)=>e.open')
 host.get_by_role('button',name='再抽選',exact=True).click();host.get_by_text('更新しました。').wait_for();assert state['rounds'][0]['pairVersion']==1
 p=pages[0];p.get_by_role('button',name='最新情報を取得').click();p.get_by_text('現在 1/1回戦').wait_for();assert '秘密デッキ2' not in p.locator('body').inner_text();assert p.get_by_role('button',name='結果登録',exact=True).count()==1
 p.get_by_role('button',name='結果登録',exact=True).click();p.locator('[name=result]').select_option('a');p.locator('[name=sideA]').select_option('6');p.locator('[name=sideB]').select_option('3');p.locator('[name=first]').select_option('a');p.get_by_role('button',name='確定登録').click();p.get_by_text('1/2 件登録済み',exact=False).wait_for()
 host.get_by_role('button',name='最新情報を取得').click();host.get_by_text('1/2 件登録済み',exact=False).wait_for();host.get_by_role('button',name='結果登録',exact=True).click();host.locator('[name=result]').select_option('draw');host.locator('[name=sideA]').select_option('0');host.locator('[name=sideB]').select_option('0');host.get_by_role('button',name='確定登録').click();host.get_by_role('button',name='大会終了・結果公開').click();host.get_by_text('最終順位',exact=True).wait_for();host.get_by_text('大会別デッキ使用率・勝率').wait_for();assert '25.00%' in host.locator('body').inner_text()
 p.get_by_role('button',name='最新情報を取得').click();p.get_by_text('個人別対戦結果').wait_for();m=next(m for m in state['rounds'][0]['matches'] if 1 in (m['a'],m['b']));opp=m['b'] if m['a']==1 else m['a'];body=p.locator('body').inner_text();assert '秘密デッキ'+str(opp) in body
 for i in range(2,5):
  if i!=opp: assert '秘密デッキ'+str(i) not in body
 host.get_by_role('button',name='大会を保存して初期化').click();host.get_by_role('heading',name='新しい大会を作成',exact=True).wait_for();assert not errors,errors
 host.get_by_role('button',name='ユーザー管理',exact=True).click();host.locator('#userSearch').fill('@player1');assert host.locator('#userRows .user32').count()==1
 host.locator('#userRows').get_by_role('button',name='PWリセット').click();host.get_by_text('発行設定コード一覧（主催者のみ）').wait_for();assert host.locator('code').first.inner_text()=='new123456789abc'
 host.get_by_role('button',name='一覧を閉じる').click();assert host.get_by_role('button',name='操作履歴',exact=True).count()==0;assert host.get_by_role('button',name='累積・デッキ分析',exact=True).count()==0
 host.locator('#userRows').get_by_role('button',name='削除',exact=True).click();host.get_by_text('ユーザーを削除しました。').wait_for();assert not any(u['twitterId']=='player1' for u in users);assert state['players'][0]['twitterId']=='player1'
 host.get_by_role('button',name='大会URL・QR',exact=True).click();host.locator('.qr32').wait_for();assert host.get_by_role('button',name='大会URL・QR',exact=True).get_attribute('aria-pressed')=='true';assert host.locator('#userRows').count()==0;assert host.get_by_text('大会別デッキ使用率・勝率').count()==0;assert host.get_by_text('全体の累積戦績・デッキ分析').count()==0
 host.get_by_role('button',name='大会管理',exact=True).click();host.locator('#eventPick').select_option('1');host.get_by_text('大会別デッキ使用率・勝率').wait_for();host.get_by_role('button',name='この大会を削除').click();host.get_by_role('heading',name='新しい大会を作成').wait_for();assert state is None;assert len(users)==3
 host.locator('#bulkBox summary').click();host.locator('#bulkText').fill('N1,@n1\nN2,@n2');host.get_by_role('button',name='一括入力を反映').click();assert host.locator('[name=count]').input_value()=='2';assert host.locator('[name=name0]').input_value()=='N1'
 host.get_by_role('button',name='既存ユーザーから一括選択',exact=True).click();host.locator('#pickerDialog[open]').wait_for();host.locator('#pickSearch').fill('player2');host.locator('[data-pick]').check();host.get_by_role('button',name='選択したユーザーを入力欄に追加').click();assert host.locator('[name=count]').input_value()=='3';assert host.locator('#pickerDialog[open]').count()==0
 host.set_viewport_size({'width':320,'height':800});assert host.evaluate('document.documentElement.scrollWidth<=innerWidth');host.get_by_role('button',name='既存ユーザーから一括選択',exact=True).click();host.locator('#pickerDialog[open]').wait_for();assert host.evaluate('document.querySelector("#pickerDialog").getBoundingClientRect().width<=innerWidth');host.get_by_role('button',name='閉じる',exact=True).click()
 host.locator('[name=title]').fill('Cancelled test');host.get_by_role('button',name='参加者確定・設定コード発行').click();host.get_by_role('button',name='強制終了（中止）').wait_for();assert host.get_by_role('button',name='大会開始・第1回戦を抽選').is_enabled();
 assert all(not person['deck'] for person in state['players'])
 host.get_by_role('button',name='最新情報を取得').click();host.get_by_role('button',name='大会開始・第1回戦を抽選').click();host.get_by_text('現在 1/4回戦').wait_for();host.get_by_role('button',name='開始／再開').click();host.get_by_text('更新しました。').wait_for();assert state['timer']['running'];host.get_by_role('button',name='結果登録',exact=True).first.click();host.locator('[name=result]').select_option('a');host.locator('[name=sideA]').select_option('6');host.locator('[name=sideB]').select_option('3');host.get_by_role('button',name='確定登録').click();host.get_by_text('更新しました。').wait_for();assert any(m['result']=='a' for m in state['rounds'][0]['matches']);host.get_by_role('button',name='強制終了（中止）').click();host.get_by_role('heading',name='新しい大会を作成').wait_for();assert state['phase']=='cancelled' and state['timer'] is None and archived;host.locator('#eventPick').select_option('1');host.get_by_text('大会は中止されました').wait_for();assert host.get_by_text('大会別デッキ使用率・勝率').count()==0
 # Player retains own analysis, no admin menus.
 p.get_by_role('button',name='個人累積戦績',exact=True).click();p.get_by_text('デッキ別戦績・使用率').wait_for();assert p.get_by_role('button',name='ユーザー管理',exact=True).count()==0
 # Multi-select search and per-deck metrics on a 320px screen.
 p.set_viewport_size({'width':320,'height':800});p.get_by_role('button',name='デッキを検索・選択',exact=False).click();p.locator('#deckPicker[open]').wait_for();assert p.evaluate('document.querySelector("#deckPicker").getBoundingClientRect().width<=innerWidth');p.locator('#deckSearch').fill('秘密デッキ2');p.locator('#deckChoices input').check();p.locator('#deckApply').click();assert p.locator('.deck-card').count()==2;assert '先攻：100.00%' in p.locator('body').inner_text();assert '後攻：0.00%' in p.locator('body').inner_text()
 # Start a separate casual event using two existing identities.
 host.get_by_role('button',name='大会管理',exact=True).click();host.locator('#eventPick').select_option('');host.locator('[name=count]').fill('2');host.locator('[name=rounds]').fill('2');host.locator('[name=mode]').select_option('casual');host.locator('[name=title]').fill('交流会テスト');host.locator('[name=name0]').fill('A');host.locator('[name=id0]').fill('player2');host.locator('[name=name1]').fill('B');host.locator('[name=id1]').fill('player3');assert host.get_by_role('link',name='参加者として別タブでログイン').get_attribute('rel')=='noopener noreferrer';host.get_by_role('button',name='参加者確定・設定コード発行').click();host.get_by_text('交流会（ランダム）',exact=False).wait_for()
 a=page('player','player2');b=page('player','player3')
 for page_,deck in [(a,'OldDeck'),(b,'OtherDeck')]:page_.locator('[name=deck]').fill(deck);page_.get_by_role('button',name='デッキ名を保存').click();page_.get_by_text('準備完了：大会開始をお待ちください').wait_for()
 host.get_by_role('button',name='最新情報を取得').click();host.get_by_role('button',name='大会開始・第1回戦を抽選').click();host.get_by_text('現在 1/2回戦').wait_for();a.get_by_role('button',name='最新情報を取得').click();a.get_by_text('現在 1/2回戦').wait_for();assert a.locator('#deckForm').count()==0;assert 'OtherDeck' not in a.locator('body').inner_text()
 host.get_by_role('button',name='結果登録',exact=True).click();host.locator('[name=result]').select_option('a');host.locator('[name=sideA]').select_option('6');host.locator('[name=sideB]').select_option('3');host.get_by_role('button',name='確定登録').click();host.get_by_text('次回戦に向けてデッキ変更が可能です。').wait_for();a.get_by_role('button',name='最新情報を取得').click();a.locator('#deckForm').wait_for();a.locator('[name=deck]').fill('NewDeck');a.get_by_role('button',name='デッキ名を保存').click();a.get_by_text('次回戦のデッキを保存済み').wait_for();host.get_by_role('button',name='最新情報を取得').click();host.get_by_role('button',name='次回戦の対戦表を生成').click();host.get_by_text('現在 2/2回戦').wait_for();assert 'OldDeck' in str(state['rounds'][0]);assert 'NewDeck' not in str(state['rounds'][0]);assert 'NewDeck' in str(state['rounds'][1])
 assert not errors,errors
 # New event: add an existing or new entrant after the first pairing.
 host.get_by_role('button',name='強制終了（中止）').click();host.get_by_role('heading',name='新しい大会を作成').wait_for();host.locator('[name=count]').fill('2');host.locator('[name=rounds]').fill('2');host.locator('[name=mode]').select_option('swiss');host.locator('[name=title]').fill('途中参加テスト');host.locator('[name=name0]').fill('Late A');host.locator('[name=id0]').fill('late_a');host.locator('[name=name1]').fill('Late B');host.locator('[name=id1]').fill('late_b');host.get_by_role('button',name='参加者確定・設定コード発行').click();host.get_by_role('heading',name='途中参加テスト',exact=True).wait_for()
 la=page('player','late_a');lb=page('player','late_b')
 for p in [la,lb]:p.locator('[name=deck]').fill('TestDeck');p.get_by_role('button',name='デッキ名を保存').click();p.get_by_text('準備完了：大会開始をお待ちください').wait_for()
 host.get_by_role('button',name='最新情報を取得').click();host.get_by_role('button',name='大会開始・第1回戦を抽選').click();host.get_by_text('現在 1/2回戦').wait_for();old_round=copy.deepcopy(state['rounds'][0])
 host.get_by_role('button',name='参加者を追加',exact=True).click();host.locator('#lateJoinDialog[open]').wait_for();host.locator('#lateJoinForm [name=name]').fill('Late C');host.locator('#lateJoinForm [name=twitterId]').fill('@late_c');host.get_by_role('button',name='追加を確定').click();host.locator('#participantList summary').click();host.locator('.user32 small').filter(has_text='第2回戦から参加').wait_for();assert state['rounds'][0]==old_round and state['players'][-1]['joinRound']==2
 lc=page('player','late_c');lc.get_by_text('第2回戦から参加します。現在の回戦は対戦なしです。').wait_for();lc.locator('[name=deck]').fill('Late Deck');lc.get_by_role('button',name='デッキ名を保存').click();lc.get_by_text('次回戦のデッキを保存済み').wait_for()
 host.get_by_role('button',name='最新情報を取得').click();host.get_by_role('button',name='結果登録',exact=True).click();host.locator('[name=result]').select_option('a');host.locator('[name=sideA]').select_option('6');host.locator('[name=sideB]').select_option('3');host.get_by_role('button',name='確定登録').click();host.get_by_role('button',name='次回戦の対戦表を生成').click();host.get_by_text('現在 2/2回戦').wait_for();assert any(3 in (m['a'],m['b']) for m in state['rounds'][1]['matches']);assert all(3 not in (m['a'],m['b']) for m in state['rounds'][0]['matches']);assert host.get_by_role('button',name='参加者を追加',exact=True).count()==0
 assert not errors,errors
 # Pre-start individual cancellation, then calendar registration and participant response.
 host.get_by_role('button',name='途中終了・結果公開',exact=True).click();host.get_by_text('途中終了：確定済みの対戦結果のみ集計しています。').wait_for();assert state['phase']=='finished' and state['timer'] is None and state['endedEarly'];assert state['rounds'][0]['matches'][0]['result']=='a';assert any(m['result'] is None for m in state['rounds'][1]['matches']);assert host.get_by_text('未確定（集計対象外）',exact=True).count()>=1;host.get_by_role('button',name='大会を保存して初期化').click();host.get_by_role('heading',name='新しい大会を作成').wait_for()
 host.locator('[name=count]').fill('3');host.locator('[name=title]').fill('取消テスト')
 for i,h in enumerate(['late_a','late_b','late_c']):host.locator(f'[name=name{i}]').fill('Cancel '+str(i));host.locator(f'[name=id{i}]').fill(h)
 host.get_by_role('button',name='参加者確定・設定コード発行').click();host.get_by_role('heading',name='取消テスト').wait_for();host.get_by_role('button',name='大会設定変更',exact=True).click();host.locator('#tournamentSettingsDialog[open]').wait_for();assert host.evaluate('document.querySelector("#tournamentSettingsDialog").getBoundingClientRect().width<=innerWidth');host.keyboard.press('Escape');assert host.locator('#tournamentSettingsDialog[open]').count()==0;host.locator('#participantList summary').click();host.locator('.user32').filter(has_text='Cancel 1').get_by_role('button',name='参加取消').click();host.get_by_text('Cancel 1',exact=False).wait_for(state='detached');assert len(state['players'])==2
 host.get_by_role('button',name='イベントカレンダー',exact=True).click();day=(datetime.now(timezone(timedelta(hours=9)))+timedelta(days=2)).strftime('%Y-%m-%d')
 if day[:7]!=datetime.now(timezone(timedelta(hours=9))).strftime('%Y-%m'):host.get_by_role('button',name='翌月').click()
 host.locator('[data-action="calday:'+day+'"]').click();host.get_by_role('button',name='イベントを登録').click();assert host.locator('[name=startAt]').input_value()==day+'T13:00';assert host.locator('[name=endAt]').input_value()==day+'T17:00';host.locator('[name=locationDetail]').fill('3階 Room A');host.locator('[name=venueUrl]').fill('https://example.com/venue');host.locator('[name=plannedCount]').fill('12')
 for key,val in [('title','次回交流会'),('location','神田'),('startAt',day+'T13:00'),('endAt',day+'T16:00')]:host.locator('#calForm [name='+key+']').fill(val)
 assert host.locator('#calForm textarea').count()==0;assert not host.locator('#calFeeField').is_visible();host.locator('[name=feeEnabled]').check();host.locator('[name=feeYen]').fill('500');host.get_by_role('button',name='イベントを保存').click();host.get_by_role('heading',name='次回交流会').wait_for();assert host.get_by_text('ダメカン（ダメージカウンター）',exact=True).is_visible();assert host.get_by_text('参加費：500円',exact=True).count()>=1;assert host.get_by_text('予定人数：12名').is_visible();assert host.get_by_text('開催場所詳細：3階 Room A').is_visible();assert host.get_by_role('link',name='会場詳細・地図を開く').get_attribute('href')=='https://example.com/venue';assert host.get_by_role('button',name='このイベントから大会を作成').is_disabled()
 lc.get_by_role('button',name='イベントカレンダー',exact=True).click()
 if host.locator('body').inner_text() and day[:7]!=datetime.now(timezone(timedelta(hours=9))).strftime('%Y-%m'):lc.get_by_role('button',name='翌月').click()
 lc.get_by_role('button',name='詳細・出欠').click();lc.get_by_role('heading',name='次回交流会').wait_for();assert lc.get_by_text('レギュレーションに沿った60枚デッキ',exact=True).is_visible()
 assert lc.get_by_role('button',name='参加希望を登録').is_disabled();assert not responses
 lc.locator('#calRsvp [name=consent]').check();assert lc.get_by_role('button',name='参加希望を登録').is_disabled();lc.locator('#calRsvp [name=confirmed]').check();lc.get_by_role('button',name='参加希望を登録').click();lc.get_by_text('回答：参加希望',exact=True).wait_for();assert responses[(1,'late_c')]['status']=='yes'
 lc.get_by_role('button',name='不参加を登録').click();lc.get_by_text('回答：不参加',exact=True).wait_for()
 host.get_by_role('button',name='カレンダーへ戻る').click();host.get_by_role('button',name='詳細・出欠').click();host.get_by_text('不参加 1名',exact=False).wait_for()
 assert not errors,errors
 host.get_by_role('button',name='カレンダーへ戻る').click();assert host.evaluate('''()=>{const b=[...document.querySelectorAll('.nav-grid button')].map(x=>x.getBoundingClientRect());return b.length===4&&b.slice(0,3).every(r=>Math.abs(r.width-b[0].width)<1&&r.height===b[0].height&&r.y===b[0].y)&&b[3].y>b[0].bottom&&Math.abs(b[3].height-b[0].height)<1}''');assert host.evaluate('''()=>{const b=[...document.querySelectorAll('.cal-day')].map(x=>x.getBoundingClientRect());return b.every(r=>Math.abs(r.width-b[0].width)<1&&r.height===b[0].height)}''')
 # Default monthly view; selecting a day filters only matching events, refresh preserves it.
 other_day=day[:8]+('02' if day.endswith('-01') else '01')
 schedules[2]=dict(schedules[1],id=2,title='別日の交流会',startAt=other_day+'T13:00+09:00',endAt=other_day+'T17:00+09:00')
 host.get_by_role('button',name='再取得',exact=True).click();host.get_by_text('別日の交流会',exact=True).wait_for();assert host.get_by_role('button',name='詳細・出欠').count()==2
 assert host.get_by_role('button',name='月の全イベント').is_disabled()
 host.locator('[data-action="calday:'+day+'"]').click();assert host.get_by_role('button',name='詳細・出欠').count()==1;assert host.get_by_text('次回交流会',exact=True).is_visible();assert host.get_by_text('別日の交流会',exact=True).count()==0
 host.get_by_role('button',name='再取得',exact=True).click();host.get_by_text('更新しました。').wait_for();assert host.get_by_role('button',name='詳細・出欠').count()==1
 host.get_by_role('button',name='月の全イベント').click();assert host.get_by_role('button',name='詳細・出欠').count()==2
 host.locator('[data-action="calday:'+other_day+'"]').click();assert host.get_by_text('別日の交流会',exact=True).is_visible();assert host.get_by_text('次回交流会',exact=True).count()==0
 host.get_by_role('button',name='大会URL・QR').click();host.get_by_role('button',name='イベントカレンダー',exact=True).click();host.get_by_text('別日の交流会',exact=True).wait_for();assert host.get_by_role('button',name='詳細・出欠').count()==2
 del schedules[2]
 host.get_by_role('button',name='大会管理',exact=True).click();host.get_by_role('button',name='強制終了（中止）').click();host.get_by_role('heading',name='新しい大会を作成').wait_for();host.get_by_role('button',name='イベントカレンダー',exact=True).click();host.get_by_role('button',name='詳細・出欠').click();host.get_by_role('button',name='このイベントから大会を作成').click();host.locator('#createForm').wait_for();assert host.locator('[name=title]').input_value()=='次回交流会';assert host.locator('[name=count]').input_value()=='12';host.locator('[name=count]').fill('2');host.locator('[name=count]').press('Tab');host.locator('[name=name0]').fill('Late A');host.locator('[name=id0]').fill('late_a');host.locator('[name=name1]').fill('Late B');host.locator('[name=id1]').fill('late_b');host.get_by_role('button',name='参加者確定・設定コード発行').click();host.get_by_role('heading',name='次回交流会',exact=True).wait_for();assert schedules[1]['tournamentId']==1 and state['settings']['count']==2
 print('V3.9 mocked UI: uniform navigation/calendar, fixed checklist, optional fee and two consent checks: PASS')
 print('V3.8 mocked UI: cancel registration, calendar, event details and consent/RSVP: PASS')
 print('V3.7 mocked UI: late entrant dialog, registration, preserved pairing and next round: PASS')
 print('V3.6 mocked UI: setup code, password confirmation, no password in sessionStorage: PASS')
 print('V3.4 mocked UI: multi-deck modal, separate participant login link, casual round deck change and snapshots: PASS')
 print('V3.3 mocked UI: modal picker, tab isolation, user deletion/history retention, tournament deletion, forced cancellation, event deck analysis, participant cumulative, 320px: PASS')
 print('Mobile Chromium: admin + 4 player contexts, create/passwords/decks/pairing/results/finish/privacy display/archive: PASS (mock API)');browser.close()
