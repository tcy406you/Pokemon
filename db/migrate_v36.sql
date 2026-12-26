-- Ver.3.6: participant-controlled passwords; existing hashes and event rows are not rewritten.
begin;
select pg_advisory_xact_lock(774301);
do $$ begin
 if exists(select 1 from pokeca_private.events where not archived) then raise exception '大会を終了・保存してから更新してください'; end if;
 if to_regclass('pokeca_private.my_decks') is null then raise exception 'Ver.3.5が必要です'; end if;
end $$;
alter table pokeca_private.accounts add column if not exists password_setup_required boolean not null default false;
alter table pokeca_private.accounts add column if not exists setup_expires_at timestamptz;
create or replace function pokeca_private.authenticate(p_role text,p_handle text,p_password text,p_new_password text) returns jsonb
language plpgsql set search_path='' as $$
declare a pokeca_private.accounts%rowtype; k text; token text; lim pokeca_private.attempts%rowtype; h text:=lower(regexp_replace(trim(p_handle),'^@',''));
begin
 if p_role is null or p_role not in ('admin','player') or h is null or h !~ '^[a-z0-9_]{1,30}$' or p_password is null or octet_length(p_password)>72 then return jsonb_build_object('error','IDまたはパスワードが違います'); end if;
 select * into a from pokeca_private.accounts where role=p_role and handle=h for update;
 k:=case when a.id is null then 'unknown' else p_role||':'||a.id end;
 perform pg_advisory_xact_lock(hashtextextended('pokeca-login:'||k,0));
 insert into pokeca_private.attempts values(k,0,now()+interval '5 minutes') on conflict(key) do nothing;
 select * into lim from pokeca_private.attempts where key=k for update;
 if lim.until_at<=now() then update pokeca_private.attempts set n=0,until_at=now()+interval '5 minutes' where key=k; lim.n:=0; end if;
 if lim.n>=8 then return jsonb_build_object('error','試行回数上限。5分ほど経ってから再試行してください'); end if;
 if a.id is null or a.password_hash is distinct from extensions.crypt(p_password,a.password_hash) then
  update pokeca_private.attempts set n=n+1 where key=k;
  return jsonb_build_object('error','IDまたはパスワードが違います');
 end if;
 if a.password_setup_required then
  if a.role<>'player' or a.setup_expires_at is null or a.setup_expires_at<=now() then
   return jsonb_build_object('error','設定コードの有効期限が切れています。主催者に再発行を依頼してください');
  end if;
  if p_new_password is null then
   return jsonb_build_object('setupRequired',true);
  end if;
  if length(p_new_password) not between 12 and 72 or p_new_password ~ '[^A-Za-z0-9]' or p_new_password !~ '[A-Za-z]' or p_new_password !~ '[0-9]' or p_new_password=p_password then
   return jsonb_build_object('error','パスワードは半角英字・数字の両方を含む12～72文字で、設定コードとは別のものにしてください');
  end if;
  update pokeca_private.accounts set password_hash=extensions.crypt(p_new_password,extensions.gen_salt('bf',12)),password_setup_required=false,setup_expires_at=null where id=a.id;
  delete from pokeca_private.sessions where account_id=a.id;
 elsif p_new_password is not null then
  return jsonb_build_object('error','IDまたは設定コードが違います');
 end if;
 delete from pokeca_private.attempts where key=k;
 delete from pokeca_private.sessions where expires_at<=now();
 token:=encode(extensions.gen_random_bytes(32),'hex');
 insert into pokeca_private.sessions(token_hash,account_id) values(encode(extensions.digest(token,'sha256'),'hex'),a.id);
 return jsonb_build_object('token',token,'role',a.role,'handle',a.handle);
end $$;


revoke all on function pokeca_private.authenticate(text,text,text,text) from public,pokeca_runtime;
create or replace function public.pokeca_login(p_role text,p_handle text,p_password text) returns jsonb
language sql security definer set search_path='' as $$
 select pokeca_private.authenticate(p_role,p_handle,p_password,null::text)
$$;
create or replace function public.pokeca_set_password(p_handle text,p_code text,p_new_password text) returns jsonb
language sql security definer set search_path='' as $$
 select case when p_new_password is null then jsonb_build_object('error','新しいパスワードを入力してください') else pokeca_private.authenticate('player',p_handle,p_code,p_new_password) end
$$;
revoke all on function public.pokeca_set_password(text,text,text) from public,pokeca_runtime;
grant execute on function public.pokeca_set_password(text,text,text) to pokeca_runtime;
revoke all on function public.pokeca_login(text,text,text) from public,pokeca_runtime;
grant execute on function public.pokeca_login(text,text,text) to pokeca_runtime;
create or replace function public.pokeca_api(p_token text,p_action text,p_data jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 a pokeca_private.accounts%rowtype; e pokeca_private.events%rowtype;
 s jsonb; players jsonb; rs jsonb; r jsonb; ms jsonb; m jsonb; p jsonb; q jsonb; item jsonb; visible jsonb; history jsonb;
 me int; i int; j int; k int; ri int; mi int; n int; nr int; minutes int; aid bigint; eventid bigint;
 title text; eventmode text; h text; nm text; pw text; dk text; dc text; deckid bigint; res text; sa int; sb int; ids int[]; active int[]; used int[]; seeds int[]; bye_count int; tbl int; x int; y int; creds jsonb:='[]';
 admin boolean; found_me boolean; deadline bigint; remaining bigint; nowms bigint:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
begin
 if p_token is null or p_token !~ '^[0-9a-f]{64}$' then raise exception 'AUTH: ログインしてください'; end if;
 select ac.* into a from pokeca_private.accounts ac join pokeca_private.sessions se on se.account_id=ac.id where se.token_hash=encode(extensions.digest(p_token,'sha256'),'hex') and se.expires_at>now();
 if a.id is null or a.password_setup_required then raise exception 'AUTH: セッション期限切れです'; end if;
 admin:=a.role='admin';
 if admin and p_action not in ('list','get','users','audit','analysis','deck_history','logout') then perform pg_advisory_xact_lock(774301); end if;
 if p_action='logout' then delete from pokeca_private.sessions where token_hash=encode(extensions.digest(p_token,'sha256'),'hex'); return '{}'::jsonb; end if;
 if p_action is null or jsonb_typeof(p_data) is distinct from 'object' then raise exception '操作が不正です'; end if;
 if p_action='create' then
  if not admin then raise exception '権限がありません'; end if;
  perform pg_advisory_xact_lock(774301);
  if exists(select 1 from pokeca_private.events where not archived) then raise exception '進行中の大会があります'; end if;
  title:=trim(p_data->>'title'); n:=(p_data->>'count')::int; nr:=(p_data->>'rounds')::int; minutes:=(p_data->>'minutes')::int;
  if title is null or length(title) not between 1 and 100 or n is null or n not between 2 and 32 or nr is null or nr not between 1 and 30 or minutes is null or minutes not between 1 and 180 or jsonb_typeof(p_data->'players') is distinct from 'array' or jsonb_array_length(p_data->'players')<>n then raise exception '大会設定が不正です'; end if;
  eventmode:=coalesce(p_data->>'mode','swiss'); if eventmode not in ('swiss','casual') then raise exception '開催形式が不正です'; end if;
  players:='[]'; i:=0; select array_agg(v order by random()) into seeds from generate_series(1,n) v;
  for p in select value from jsonb_array_elements(p_data->'players') loop
   i:=i+1; nm:=trim(p->>'name'); h:=lower(regexp_replace(trim(p->>'twitterId'),'^@',''));
   if nm is null or length(nm) not between 1 and 60 or h is null or h !~ '^[a-z0-9_]{1,15}$' then raise exception '名前・Twitter IDを確認してください'; end if;
   if exists(select 1 from jsonb_array_elements(players) z where z->>'twitterId'=h or z->>'name'=nm) then raise exception '名前またはTwitter IDが重複しています'; end if;
   aid:=null; pw:=null;
   select id into aid from pokeca_private.accounts where role='player' and handle=h for update;
   if aid is null then
    pw:=encode(extensions.gen_random_bytes(16),'hex');
    insert into pokeca_private.accounts(role,handle,password_hash,display_name,password_setup_required,setup_expires_at) values('player',h,extensions.crypt(pw,extensions.gen_salt('bf',10)),nm,true,now()+interval '7 days') returning id into aid;
   else
    update pokeca_private.accounts set display_name=coalesce(display_name,nm) where id=aid;
   end if;
   players:=players||jsonb_build_array(jsonb_build_object('id',i,'accountId',aid,'name',nm,'twitterId',h,'seed',seeds[i],'deck','','logged',false,'dropped',false));
   if pw is not null then creds:=creds||jsonb_build_array(jsonb_build_object('name',nm,'twitterId',h,'password',pw)); end if;
  end loop;
  s:=jsonb_build_object('phase','ready','settings',jsonb_build_object('title',title,'count',n,'rounds',nr,'minutes',minutes,'mode',eventmode),'players',players,'rounds','[]'::jsonb,'timer',null);
  insert into pokeca_private.events(state) values(s) returning id into eventid;
  perform pokeca_private.log_action(a.id,p_action,eventid,null);
  return jsonb_build_object('id',eventid,'credentials',creds);
 end if;
 if p_action in ('users','user_reset','user_update','user_delete','audit') then
  if not admin then raise exception '権限がありません'; end if;
  if p_action='users' then
   select coalesce(jsonb_agg(jsonb_build_object('id',ac.id,'name',coalesce(ac.display_name,ac.handle),'twitterId',ac.handle,'count',coalesce(t.cnt,0),'lastAt',t.last_at,'setupRequired',ac.password_setup_required,'setupExpiresAt',ac.setup_expires_at) order by ac.handle),'[]') into history
   from pokeca_private.accounts ac left join lateral (select count(*) cnt,max(ev.created_at) last_at from pokeca_private.events ev where exists(select 1 from jsonb_array_elements(ev.state->'players') z where (z->>'accountId')::bigint=ac.id)) t on true where ac.role='player';
   return jsonb_build_object('users',history);
  elsif p_action='audit' then
   select coalesce(jsonb_agg(to_jsonb(t) order by t.id desc),'[]') into history from (select l.id,l.at,l.actor_id,l.action,l.event_id,l.target_id,l.detail,ac.handle actor from pokeca_private.audit_log l left join pokeca_private.accounts ac on ac.id=l.actor_id order by l.id desc limit 200) t;
   return jsonb_build_object('audit',history);
  end if;
  aid:=(p_data->>'accountId')::bigint;
  select handle,display_name into h,nm from pokeca_private.accounts where id=aid and role='player' for update;
  if not found then raise exception 'ユーザーがありません'; end if;
  if p_action='user_delete' then
   if p_data->>'confirm' is distinct from h then raise exception '削除確認が一致しません'; end if;
   if exists(select 1 from pokeca_private.events ev where not ev.archived and ev.state->>'phase' in ('ready','running') and exists(select 1 from jsonb_array_elements(ev.state->'players') z where (z->>'accountId')::bigint=aid)) then raise exception '準備中・開催中の大会に登録されたユーザーは削除できません'; end if;
   -- Events contain immutable snapshots, not foreign keys to accounts. Keep historic results.
   delete from pokeca_private.attempts where key='player:'||aid;
   delete from pokeca_private.accounts where id=aid and role='player';
   perform pokeca_private.log_action(a.id,p_action,null,aid);
   return jsonb_build_object('ok',true);
  end if;
  if p_action='user_update' then
   h:=lower(regexp_replace(trim(p_data->>'twitterId'),'^@','')); nm:=trim(p_data->>'name');
   if nm is null or length(nm) not between 1 and 60 or h is null or h !~ '^[a-z0-9_]{1,15}$' then raise exception '名前・Twitter IDを確認してください'; end if;
   if exists(select 1 from pokeca_private.accounts where role='player' and handle=h and id<>aid) then raise exception 'Twitter IDが重複しています'; end if;
   if exists(select 1 from pokeca_private.accounts where id=aid and handle<>h) then
    delete from pokeca_private.sessions where account_id=aid;
    delete from pokeca_private.attempts where key='player:'||aid;
   end if;
   update pokeca_private.accounts set handle=h,display_name=nm where id=aid;
  else
   pw:=encode(extensions.gen_random_bytes(16),'hex');
   update pokeca_private.accounts set password_hash=extensions.crypt(pw,extensions.gen_salt('bf',10)),password_setup_required=true,setup_expires_at=now()+interval '7 days' where id=aid;
   delete from pokeca_private.sessions where account_id=aid;
   delete from pokeca_private.attempts where key='player:'||aid;
   creds:=jsonb_build_array(jsonb_build_object('name',coalesce(nm,h),'twitterId',h,'password',pw));
  end if;
  -- Past snapshots are immutable. Update current identity and readiness only.
  for e in select * from pokeca_private.events where not archived and state->>'phase' in ('ready','running') and exists(select 1 from jsonb_array_elements(state->'players') z where (z->>'accountId')::bigint=aid) for update loop
   s:=e.state;
   select (ord-1)::int into i from jsonb_array_elements(s->'players') with ordinality z(value,ord) where (value->>'accountId')::bigint=aid;
   if p_action='user_reset' then s:=jsonb_set(s,array['players',i::text,'logged'],'false');
   else
    -- Keep tournament display names stable; current login ID is shown accurately.
    s:=jsonb_set(s,array['players',i::text,'twitterId'],to_jsonb(h));
    s:=jsonb_set(s,array['players',i::text,'logged'],'false');
   end if;
   update pokeca_private.events set state=s,revision=revision+1 where id=e.id;
  end loop;
  perform pokeca_private.log_action(a.id,p_action,null,aid);
  return jsonb_build_object('ok',true,'credentials',creds);
 end if;
 if p_action in ('my_decks','my_deck_save','my_deck_archive') then
  if admin then raise exception '権限がありません'; end if;
  if p_action='my_decks' then
   select coalesce(jsonb_agg(jsonb_build_object('id',d.id,'name',d.name,'code',d.code,'archived',d.archived) order by d.archived,d.updated_at desc,d.id desc),'[]'::jsonb) into history from pokeca_private.my_decks d where d.account_id=a.id;
   return jsonb_build_object('decks',history);
  end if;
  perform 1 from pokeca_private.accounts ac where ac.id=a.id for update;
  deckid:=(p_data->>'deckId')::bigint;
  if p_action='my_deck_archive' then
   update pokeca_private.my_decks d set archived=coalesce((p_data->>'archived')::boolean,true),updated_at=now() where d.id=deckid and d.account_id=a.id;
   if not found then raise exception 'デッキがありません'; end if;
  else
   dk:=trim(p_data->>'name'); dc:=coalesce(trim(p_data->>'code'),'');
   if dk is null or length(dk) not between 1 and 80 or (dc<>'' and dc !~ '^[A-Za-z0-9]{6}(-[A-Za-z0-9]{6}){2}$') then raise exception 'デッキ名・コード形式を確認してください'; end if;
   if deckid is not null then
    if not exists(select 1 from pokeca_private.my_decks d where d.id=deckid and d.account_id=a.id) then raise exception 'デッキがありません'; end if;
    if exists(select 1 from pokeca_private.my_decks d where d.account_id=a.id and d.name=dk and d.code=dc and d.id<>deckid) then raise exception '同じデッキが登録済みです'; end if;
    update pokeca_private.my_decks d set name=dk,code=dc,updated_at=now() where d.id=deckid and d.account_id=a.id;
   else
    if not exists(select 1 from pokeca_private.my_decks d where d.account_id=a.id and d.name=dk and d.code=dc) and (select count(*) from pokeca_private.my_decks d where d.account_id=a.id)>=200 then raise exception 'マイデッキは最大200件です'; end if;
    insert into pokeca_private.my_decks(account_id,name,code) values(a.id,dk,dc) on conflict(account_id,name,code) do update set archived=false,updated_at=now();
   end if;
  end if;
  return jsonb_build_object('ok',true);
 end if;
 if p_action='deck_history' then
  if admin then raise exception '権限がありません'; end if;
  select coalesce(jsonb_agg(hist.deck order by hist.last_id desc,hist.deck),'[]'::jsonb) into history from (
   select trim(d.dk) as deck,max(d.event_id) as last_id from (
    select ev.id as event_id,pl->>'deck' as dk from pokeca_private.events ev cross join lateral jsonb_array_elements(ev.state->'players') pl where ev.state->>'phase'='finished' and (pl->>'accountId')::bigint=a.id
    union all
    select ev.id,case when mm->>'a'=pl->>'id' then coalesce(mm->>'deckA',pl->>'deck') else coalesce(mm->>'deckB',pl->>'deck') end from pokeca_private.events ev cross join lateral jsonb_array_elements(ev.state->'players') pl cross join lateral jsonb_array_elements(ev.state->'rounds') rr cross join lateral jsonb_array_elements(rr->'matches') mm where ev.state->>'phase'='finished' and (pl->>'accountId')::bigint=a.id and (mm->>'a'=pl->>'id' or mm->>'b'=pl->>'id') and mm->>'result' in ('a','b','draw')
   ) d where length(trim(d.dk)) between 1 and 80 group by trim(d.dk)
  ) hist;
  return jsonb_build_object('decks',history);
 end if;
 if p_action='analysis' then
  aid:=case when admin then (p_data->>'accountId')::bigint else a.id end;
  if admin and aid is not null and not exists(select 1 from pokeca_private.accounts where id=aid and role='player') then raise exception 'ユーザーがありません'; end if;
  -- Only finished events; player gets own rows, never an unrelated deck.
  select coalesce(jsonb_agg(jsonb_build_object('eventId',ev.id,'deck',coalesce(case when mm->>'a'=pl->>'id' then mm->>'deckA' else mm->>'deckB' end,pl->>'deck'),'deckCode',case when mm->>'a'=pl->>'id' then mm->>'codeA' else mm->>'codeB' end,'opponentDeck',case when mm->>'a'=pl->>'id' then coalesce(mm->>'deckB',other.opp->>'deck') else coalesce(mm->>'deckA',other.opp->>'deck') end,'result',case when mm->>'result'='bye' then 'bye' when mm->>'result'='draw' then 'draw' when (mm->>'result'='a' and mm->>'a'=pl->>'id') or (mm->>'result'='b' and mm->>'b'=pl->>'id') then 'win' else 'lose' end,'first',case when mm->>'first' is null then null when mm->>'first'=case when mm->>'a'=pl->>'id' then 'a' else 'b' end then true else false end)), '[]') into history
  from pokeca_private.events ev cross join lateral jsonb_array_elements(ev.state->'players') pl cross join lateral jsonb_array_elements(ev.state->'rounds') rr cross join lateral jsonb_array_elements(rr->'matches') mm left join lateral (select z as opp from jsonb_array_elements(ev.state->'players') z where z->>'id'=case when mm->>'a'=pl->>'id' then mm->>'b' else mm->>'a' end) other on true
  where ev.state->>'phase'='finished' and mm->>'result' is not null and (pl->>'id'=mm->>'a' or pl->>'id'=mm->>'b') and (aid is null or (pl->>'accountId')::bigint=aid);
  select coalesce(jsonb_agg(jsonb_build_object('eventId',ev.id,'deck',pl->>'deck')), '[]') into visible from pokeca_private.events ev cross join lateral jsonb_array_elements(ev.state->'players') pl where ev.state->>'phase'='finished' and (aid is null or (pl->>'accountId')::bigint=aid);
  return jsonb_build_object('matches',history,'entries',visible,'name',case when aid is not null then (select coalesce(display_name,handle) from pokeca_private.accounts where id=aid) else null end);
 end if;
 if p_action='list' then
  select coalesce(jsonb_agg(jsonb_build_object('id',ev.id,'title',ev.state#>>'{settings,title}','phase',ev.state->>'phase','archived',ev.archived,'createdAt',ev.created_at) order by ev.archived,ev.id desc),'[]') into history
  from pokeca_private.events ev where admin or exists(select 1 from jsonb_array_elements(ev.state->'players') z where (z->>'accountId')::bigint=a.id);
  return jsonb_build_object('events',history,'role',a.role,'handle',a.handle);
 end if;
 if p_action='deck' and not admin then perform 1 from pokeca_private.accounts ac where ac.id=a.id for update; end if;
 eventid:=(p_data->>'id')::bigint;
 if eventid is null then raise exception '大会を選択してください'; end if;
 if p_action='get' then select * into e from pokeca_private.events where id=eventid;
 else select * into e from pokeca_private.events where id=eventid for update; end if;
 if e.id is null then raise exception '大会がありません'; end if;
 s:=e.state; players:=s->'players'; rs:=s->'rounds'; n:=jsonb_array_length(players); nr:=jsonb_array_length(rs); ri:=nr-1; r:=rs->ri; ms:=r->'matches';
 select (z->>'id')::int into me from jsonb_array_elements(players) z where (z->>'accountId')::bigint=a.id;
 if not admin and me is null then raise exception '権限がありません'; end if;
 if p_action='get' then
  -- Only mark first login after credential verification and access to this event.
  if not admin and s->>'phase' in ('ready','running') and not (players->(me-1)->>'logged')::boolean then
   select * into e from pokeca_private.events where id=eventid for update; if e.id is null then raise exception '大会がありません'; end if; s:=e.state; players:=s->'players'; rs:=s->'rounds';
   if s->>'phase' in ('ready','running') and not (players->(me-1)->>'logged')::boolean then
    s:=jsonb_set(s,array['players',(me-1)::text,'logged'],'true');
    update pokeca_private.events set state=s,revision=revision+1 where id=e.id returning revision into e.revision;
    players:=s->'players';
   end if;
  end if;
  if (p_data->>'knownRevision')::int=e.revision then return jsonb_build_object('unchanged',true,'revision',e.revision,'id',e.id,'serverNow',floor(extract(epoch from clock_timestamp())*1000)::bigint); end if;
  if not admin then
   -- Keep own per-match deck; reveal the opponent's snapshot only after completion, never unrelated matches.
   select coalesce(jsonb_agg(rr || jsonb_build_object('matches',(select coalesce(jsonb_agg((mm-'deckA'-'deckB'-'codeA'-'codeB') || case when mm->>'a'=me::text or (s->>'phase'='finished' and mm->>'b'=me::text) then (case when mm?'deckA' then jsonb_build_object('deckA',mm->'deckA') else '{}'::jsonb end)||(case when mm?'codeA' then jsonb_build_object('codeA',mm->'codeA') else '{}'::jsonb end) else '{}'::jsonb end || case when mm->>'b'=me::text or (s->>'phase'='finished' and mm->>'a'=me::text) then (case when mm?'deckB' then jsonb_build_object('deckB',mm->'deckB') else '{}'::jsonb end)||(case when mm?'codeB' then jsonb_build_object('codeB',mm->'codeB') else '{}'::jsonb end) else '{}'::jsonb end order by mo),'[]'::jsonb) from jsonb_array_elements(rr->'matches') with ordinality as mt(mm,mo))) order by ro),'[]'::jsonb) into rs from jsonb_array_elements(s->'rounds') with ordinality as rt(rr,ro);
   s:=jsonb_set(s,'{rounds}',rs);
  end if;
  visible:='[]';
  for p in select value from jsonb_array_elements(players) loop
   x:=(p->>'id')::int;
   if not admin then
    p:=p-'accountId'-'logged'; if x<>me then p:=p-'deckCode'; end if;
    if x<>me and (s#>>'{settings,mode}'='casual' or not (s->>'phase'='finished' and exists(select 1 from jsonb_array_elements(rs) rr cross join lateral jsonb_array_elements(rr->'matches') mm where ((mm->>'a')::int=me and (mm->>'b')::int=x) or ((mm->>'b')::int=me and (mm->>'a')::int=x)))) then p:=p-'deck'; end if;
   else p:=p-'accountId'; end if;
   visible:=visible||jsonb_build_array(p);
  end loop;
  return jsonb_build_object('state',jsonb_set(s,'{players}',visible),'revision',e.revision,'id',e.id,'me',me,'archived',e.archived,'serverNow',floor(extract(epoch from clock_timestamp())*1000)::bigint);
 end if;
 if p_action in ('event_delete','force_end') then
  if not admin then raise exception '権限がありません'; end if;
  if (p_data->>'revision')::int is distinct from e.revision then raise exception '最新の画面で再実行してください'; end if;
  if p_data->>'confirm' is distinct from (s#>>'{settings,title}') then raise exception '大会名の確認が一致しません'; end if;
  if p_action='event_delete' then
   if s->>'phase' not in ('finished','cancelled') then raise exception '終了・中止済みの大会のみ削除できます'; end if;
   perform pokeca_private.log_action(a.id,p_action,e.id,null);
   delete from pokeca_private.events where id=e.id;
  else
   if e.archived or s->>'phase' not in ('ready','running') then raise exception '準備中・開催中の大会のみ中止できます'; end if;
   -- Keep partial state for administrator recovery; exclude from finished-event analysis.
   s:=s||jsonb_build_object('phase','cancelled','timer',null);
   update pokeca_private.events set state=s,archived=true,revision=revision+1 where id=e.id;
   perform pokeca_private.log_action(a.id,p_action,e.id,null);
  end if;
  return jsonb_build_object('ok',true);
 end if;
 if e.archived then raise exception '保存済み大会は変更できません'; end if;
 if p_action='deck' then
  x:=case when admin then (p_data->>'player')::int else me end; dk:=trim(p_data->>'deck');
  if x is null or x not between 1 and n or dk is null or length(dk) not between 1 and 80 then raise exception 'デッキ名を入力してください'; end if;
  dc:=case when p_data?'deckCode' then coalesce(trim(p_data->>'deckCode'),'') else coalesce(players->(x-1)->>'deckCode','') end;
  if dc<>'' and dc !~ '^[A-Za-z0-9]{6}(-[A-Za-z0-9]{6}){2}$' then raise exception 'デッキコード形式が不正です'; end if;
  if s->>'phase' not in ('ready','running') then raise exception '大会終了後は変更できません'; end if;
  -- Recovery for an old forced-start event: initial registration only, before any first-round play.
  if s->>'phase'='running' and nr=1 and coalesce(trim(players->(x-1)->>'deck'),'')='' and not coalesce((players->(x-1)->>'dropped')::boolean,false) and r->>'pairLocked'='false' and s#>>'{timer,running}'='false' and not exists(select 1 from jsonb_array_elements(ms) z where z->>'result' in ('a','b','draw')) then
   if (p_data->>'round')::int is distinct from nr then raise exception '最新情報を取得してから登録してください'; end if;
   select coalesce(jsonb_agg(case when (z->>'a')::int=x then z||jsonb_build_object('deckA',dk,'codeA',dc) when (z->>'b')::int=x then z||jsonb_build_object('deckB',dk,'codeB',dc) else z end order by ord),'[]'::jsonb) into ms from jsonb_array_elements(ms) with ordinality m(z,ord);
   s:=jsonb_set(s,array['rounds',ri::text,'matches'],ms);
  elsif s#>>'{settings,mode}'='casual' and s->>'phase'='running' then
   if (p_data->>'round')::int is distinct from nr or nr >= (s#>>'{settings,rounds}')::int or exists(select 1 from jsonb_array_elements(ms) z where z->>'result' is null) then raise exception '全卓の結果確定後、次の対戦表生成前に変更してください'; end if;
  elsif not admin and s->>'phase'<>'ready' then raise exception '大会開始後は変更できません'; end if;
  if s#>>'{settings,mode}' is distinct from 'casual' and s->>'phase'='running' and coalesce(players->(x-1)->>'deck','')<>'' and dc is distinct from coalesce(players->(x-1)->>'deckCode','') then raise exception '大会開始後は構築コードを変更できません'; end if;
  s:=jsonb_set(jsonb_set(s,array['players',(x-1)::text,'deck'],to_jsonb(dk)),array['players',(x-1)::text,'deckCode'],to_jsonb(dc));
  if not admin and (select count(*) from pokeca_private.my_decks d where d.account_id=a.id)<200 then
    insert into pokeca_private.my_decks(account_id,name,code) values(a.id,dk,dc) on conflict(account_id,name,code) do nothing;
  end if;
 elsif p_action='reissue' then
  if s->>'phase' not in ('ready','running') then raise exception '大会終了後は変更できません'; end if;
  if not admin then raise exception '権限がありません'; end if;
  x:=(p_data->>'player')::int; if x is null or x not between 1 and n then raise exception '参加者が不正です'; end if;
  p:=players->(x-1); aid:=(p->>'accountId')::bigint; pw:=encode(extensions.gen_random_bytes(16),'hex');
  update pokeca_private.accounts set password_hash=extensions.crypt(pw,extensions.gen_salt('bf',10)),password_setup_required=true,setup_expires_at=now()+interval '7 days' where id=aid;
  delete from pokeca_private.sessions where account_id=aid;
  delete from pokeca_private.attempts where key='player:'||aid;
  s:=jsonb_set(s,array['players',(x-1)::text,'logged'],'false');
  creds:=jsonb_build_array(jsonb_build_object('name',p->>'name','twitterId',(select handle from pokeca_private.accounts where id=aid),'password',pw));
 elsif p_action='report' or p_action='correct' then
  if s->>'phase'<>'running' then raise exception '大会開催中のみ登録できます'; end if;
  if p_action='correct' and not admin then raise exception '権限がありません'; end if;
  j:=(p_data->>'round')::int; k:=(p_data->>'table')::int;
  if j is null or j not between 1 and nr or k is null or k<1 or (p_action='report' and j<>nr) then raise exception '対象回戦が不正です'; end if;
  select (ord-1)::int,value into mi,m from jsonb_array_elements(rs->(j-1)->'matches') with ordinality as mm(value,ord) where (value->>'table')::int=k;
  if m is null or m->>'b' is null then raise exception '対戦がありません'; end if;
  if not admin and me not in ((m->>'a')::int,(m->>'b')::int) then raise exception '自分の対戦のみ登録できます'; end if;
  if coalesce((rs->(j-1)->>'pairVersion')::int,0)<>coalesce((p_data->>'pairVersion')::int,0) then raise exception '対戦表が変更されました。最新情報を取得してください'; end if;
  -- First-round recovery is available only before any table has reported a result.
  -- Block result entry at every table while a current-round participant is still unregistered.
  -- Apply to admin corrections as well; they must not bypass registration.
  if j=1 and nr=1 and m->>'result' is null and exists(
   select 1 from jsonb_array_elements(players) z
   where not coalesce((z->>'dropped')::boolean,false)
     and coalesce(trim(z->>'deck'),'')=''
     and exists(select 1 from jsonb_array_elements(ms) mm where z->>'id' in (mm->>'a',mm->>'b'))
  ) then raise exception '第1回戦の参加者全員の使用デッキを登録してください'; end if;
  if p_action='report' and m->>'result' is not null then raise exception 'すでに結果登録済みです。再読込してください'; end if;
  -- Optimistic check for administrative correction only; ordinary simultaneous reports are first-wins.
  if p_action='correct' and (p_data->>'revision')::int is distinct from e.revision then raise exception '最新の結果を読み込んでください'; end if;
  res:=p_data->>'result'; sa:=(p_data->>'sideA')::int; sb:=(p_data->>'sideB')::int;
  if res is null or res not in ('a','b','draw') or sa is null or sa not between 0 and 6 or sb is null or sb not between 0 and 6 then raise exception '勝敗・双方の取得サイド0～6を入力してください'; end if;
  if p_data->>'first' is not null and p_data->>'first' not in ('a','b') then raise exception '先攻の入力が不正です'; end if;
  m:=m||jsonb_build_object('first',case when p_data?'first' then p_data->>'first' else m->>'first' end,'result',res,'sideA',sa,'sideB',sb,'reportedBy',case when admin then 'admin' else 'player' end);
  s:=jsonb_set(s,array['rounds',(j-1)::text,'matches',mi::text],m);
 else
  if not admin then raise exception '権限がありません'; end if;
  if (p_data->>'revision')::int is distinct from e.revision then raise exception '他の操作で更新されました。最新の画面で再実行してください'; end if;
  if p_action='cancel_ready' then
   if s->>'phase'<>'ready' then raise exception '開始前の大会のみ取消可能です'; end if;
   perform pokeca_private.log_action(a.id,p_action,e.id,null);
   delete from pokeca_private.events where id=e.id;
   return jsonb_build_object('ok',true);
  elsif p_action='drop' then
   if s->>'phase' not in ('ready','running') then raise exception '変更できません'; end if;
   x:=(p_data->>'player')::int; if x is null or x not between 1 and n then raise exception '参加者が不正です'; end if;
   s:=jsonb_set(s,array['players',(x-1)::text,'dropped'],to_jsonb(coalesce((p_data->>'dropped')::boolean,true)));
  elsif p_action in ('next','repair') then
   if p_action='repair' then
    if s->>'phase'<>'running' or nr=0 or coalesce((r->>'pairLocked')::boolean,true) or (s#>>'{timer,running}')::boolean or exists(select 1 from jsonb_array_elements(ms) z where z->>'result' is not null and z->>'result'<>'bye') then raise exception '対戦開始・結果登録後は対戦表を変更できません'; end if;
    rs:=rs-ri; nr:=nr-1;
   else
   if s->>'phase' not in ('ready','running') or nr >= (s#>>'{settings,rounds}')::int then raise exception '次回戦を生成できません'; end if;
   if nr>0 and exists(select 1 from jsonb_array_elements(ms) z where z->>'result' is null) then raise exception '未登録の対戦があります'; end if;
   if nr=0 and exists(select 1 from jsonb_array_elements(players) z where not (z->>'dropped')::boolean and (not (z->>'logged')::boolean or coalesce(z->>'deck','')='')) and not coalesce((p_data->>'force')::boolean,false) then raise exception '未準備の参加者がいます'; end if;
   end if;
   if exists(select 1 from jsonb_array_elements(players) z where not (z->>'dropped')::boolean and coalesce(trim(z->>'deck'),'')='') then raise exception '参加者全員の使用デッキを登録してから対戦表を生成してください'; end if;
   select array_agg((z->>'id')::int order by (z->>'id')::int) into active from jsonb_array_elements(players) z where not (z->>'dropped')::boolean;
   if coalesce(cardinality(active),0)<2 then raise exception '対戦可能な参加者が2名未満です'; end if;
   if jsonb_typeof(p_data->'matches') is distinct from 'array' then raise exception '対戦表が不正です'; end if;
   used:='{}'; bye_count:=0; tbl:=0; ms:='[]';
   for item in select value from jsonb_array_elements(p_data->'matches') loop
    x:=(item->>'a')::int; y:=(item->>'b')::int;
    if x is null or not (x=any(active)) or x=any(used) then raise exception '参加者が不正です'; end if;
    used:=array_append(used,x);
    if y is null then
     bye_count:=bye_count+1; if bye_count>1 then raise exception '不戦勝が重複しています'; end if;
     m:=jsonb_build_object('a',x,'b',null,'table',null,'result','bye','sideA',null,'sideB',null,'repeat',false);
    else
     if not (y=any(active)) or y=any(used) then raise exception '参加者が重複しています'; end if;
     used:=array_append(used,y); tbl:=tbl+1;
     m:=jsonb_build_object('a',x,'b',y,'table',tbl,'result',null,'sideA',null,'sideB',null,'repeat',exists(select 1 from jsonb_array_elements(rs) rr cross join lateral jsonb_array_elements(rr->'matches') mm where ((mm->>'a')::int=x and (mm->>'b')::int=y) or ((mm->>'a')::int=y and (mm->>'b')::int=x)));
    end if;
    m:=m||jsonb_build_object('codeA',coalesce(players->(x-1)->>'deckCode',''),'codeB',case when y is null then null else coalesce(players->(y-1)->>'deckCode','') end);
    if s#>>'{settings,mode}'='casual' then m:=m||jsonb_build_object('deckA',coalesce(players->(x-1)->>'deck',''),'deckB',case when y is null then null else coalesce(players->(y-1)->>'deck','') end); end if;
    ms:=ms||jsonb_build_array(m);
   end loop;
   if cardinality(used)<>cardinality(active) or bye_count<>cardinality(active)%2 then raise exception '対戦表に過不足があります'; end if;
   s:=s||jsonb_build_object('phase','running','rounds',rs||jsonb_build_array(jsonb_build_object('number',nr+1,'matches',ms,'pairVersion',case when p_action='repair' then coalesce((r->>'pairVersion')::int,0)+1 else 0 end,'pairLocked',false)),'timer',jsonb_build_object('running',false,'deadline',null,'remaining',(s#>>'{settings,minutes}')::bigint*60000));
  elsif p_action='timer' then
   if s->>'phase'<>'running' then raise exception '開催中のみ操作できます'; end if;
   remaining:=(s#>>'{timer,remaining}')::bigint;
   if (s#>>'{timer,running}')::boolean then remaining:=greatest(0,(s#>>'{timer,deadline}')::bigint-nowms); end if;
   if p_data->>'mode'='start' and nr=1 and exists(select 1 from jsonb_array_elements(players) z where not (z->>'dropped')::boolean and coalesce(trim(z->>'deck'),'')='') then raise exception '未登録の使用デッキがあります'; end if;
   if p_data->>'mode'='start' then s:=jsonb_set(s,'{timer}',jsonb_build_object('running',true,'deadline',nowms+remaining,'remaining',remaining)); s:=jsonb_set(s,array['rounds',ri::text,'pairLocked'],'true',true);
   elsif p_data->>'mode'='pause' then s:=jsonb_set(s,'{timer}',jsonb_build_object('running',false,'deadline',null,'remaining',remaining));
   elsif p_data->>'mode'='reset' then s:=jsonb_set(s,'{timer}',jsonb_build_object('running',false,'deadline',null,'remaining',(s#>>'{settings,minutes}')::bigint*60000));
   else raise exception 'タイマー操作が不正です'; end if;
  elsif p_action='finish' then
   if s->>'phase'<>'running' or exists(select 1 from jsonb_array_elements(ms) z where z->>'result' is null) or (nr<>(s#>>'{settings,rounds}')::int and not (coalesce((p_data->>'early')::boolean,false) and (select count(*) from jsonb_array_elements(players) z where not (z->>'dropped')::boolean)<2)) then raise exception '全回戦の結果確定後に終了してください'; end if;
   s:=s||jsonb_build_object('phase','finished','timer',null);
  elsif p_action='archive' then
   if s->>'phase'<>'finished' then raise exception '終了済み大会のみ保存できます'; end if;
   perform pokeca_private.log_action(a.id,p_action,e.id,null);
   update pokeca_private.events set archived=true,revision=revision+1 where id=e.id;
   return jsonb_build_object('ok',true);
  else raise exception '不明な操作'; end if;
 end if;
 update pokeca_private.events set state=s,revision=revision+1 where id=e.id returning revision into i;
 if admin then perform pokeca_private.log_action(a.id,p_action,e.id,case when p_action in ('reissue','deck','drop') then (players->(x-1)->>'accountId')::bigint else null end,case when p_action in ('report','correct') then jsonb_build_object('round',j,'table',k,'result',res) when p_action in ('next','repair') then jsonb_build_object('round',nr+1) else '{}'::jsonb end); end if;
 return jsonb_build_object('ok',true,'revision',i,'credentials',creds);
end $$;

revoke all on function public.pokeca_api(text,text,jsonb) from public,pokeca_runtime;
grant execute on function public.pokeca_api(text,text,jsonb) to pokeca_runtime;
commit;
