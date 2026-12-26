-- Run once in a NEW dedicated Neon PostgreSQL database. No destructive reset.
-- Execute as database owner. The Worker uses a separate least-privilege role.
begin;
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
do $$ begin
 if not exists (select 1 from pg_extension e join pg_namespace n on n.oid=e.extnamespace where e.extname='pgcrypto' and n.nspname='extensions') then raise exception 'pgcrypto must be installed in extensions schema'; end if;
end $$;
create role pokeca_runtime nologin noinherit;
revoke create on schema public from public, pokeca_runtime;
create schema if not exists pokeca_private;
revoke all on schema pokeca_private from public, pokeca_runtime;
create table pokeca_private.accounts (
 id bigint generated always as identity primary key,
 role text not null check(role in ('admin','player')),
 handle text not null,
 password_hash text not null,
 unique(role,handle)
);
create table pokeca_private.sessions (
 token_hash text primary key, account_id bigint not null references pokeca_private.accounts(id) on delete cascade,
 expires_at timestamptz not null default now()+interval '24 hours'
);
create table pokeca_private.attempts (key text primary key, n int not null, until_at timestamptz not null);
create table pokeca_private.events (
 id bigint generated always as identity primary key,
 state jsonb not null, revision int not null default 1,
 archived boolean not null default false, created_at timestamptz not null default now()
);
create unique index pokeca_one_current on pokeca_private.events ((true)) where not archived;
alter table pokeca_private.accounts enable row level security;
alter table pokeca_private.sessions enable row level security;
alter table pokeca_private.attempts enable row level security;
alter table pokeca_private.events enable row level security;
revoke all on all tables in schema pokeca_private from public,pokeca_runtime;
revoke all on all sequences in schema pokeca_private from public,pokeca_runtime;

-- SQL Editor only: create or reset administrator. Existing sessions revoked.
create function pokeca_private.set_admin(p_handle text,p_password text) returns void
language plpgsql set search_path='' as $$
declare aid bigint; h text:=lower(trim(p_handle));
begin
 if h is null or h !~ '^[a-z0-9_]{1,30}$' or p_password is null or length(p_password)<12 or octet_length(p_password)>72 then raise exception '管理者IDは英数字_、パスワードは12文字以上・72バイト以内'; end if;
 insert into pokeca_private.accounts(role,handle,password_hash) values('admin',h,extensions.crypt(p_password,extensions.gen_salt('bf',10))) on conflict(role,handle) do update set password_hash=excluded.password_hash returning id into aid;
 delete from pokeca_private.sessions where account_id=aid;
 delete from pokeca_private.attempts where key='admin:'||aid;
end $$;

-- Login: custom event app auth; no X account needed.
create function public.pokeca_login(p_role text,p_handle text,p_password text) returns jsonb
language plpgsql security definer set search_path='' as $$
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
 delete from pokeca_private.attempts where key=k;
 delete from pokeca_private.sessions where expires_at<=now();
 token:=encode(extensions.gen_random_bytes(32),'hex');
 insert into pokeca_private.sessions(token_hash,account_id) values(encode(extensions.digest(token,'sha256'),'hex'),a.id);
 return jsonb_build_object('token',token,'role',a.role,'handle',a.handle);
end $$;

-- Every mutation runs inside one transaction; lock event to prevent double submits.
-- Private state never returned unfiltered to players. Only these two RPCs are exposed.
create function public.pokeca_api(p_token text,p_action text,p_data jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 a pokeca_private.accounts%rowtype; e pokeca_private.events%rowtype;
 s jsonb; players jsonb; rs jsonb; r jsonb; ms jsonb; m jsonb; p jsonb; q jsonb; item jsonb; visible jsonb; history jsonb;
 me int; i int; j int; k int; ri int; mi int; n int; nr int; minutes int; aid bigint; eventid bigint;
 title text; h text; nm text; pw text; dk text; res text; sa int; sb int; ids int[]; active int[]; used int[]; seeds int[]; bye_count int; tbl int; x int; y int; creds jsonb:='[]';
 admin boolean; found_me boolean; deadline bigint; remaining bigint; nowms bigint:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
begin
 if p_token is null or p_token !~ '^[0-9a-f]{64}$' then raise exception 'AUTH: ログインしてください'; end if;
 select ac.* into a from pokeca_private.accounts ac join pokeca_private.sessions se on se.account_id=ac.id where se.token_hash=encode(extensions.digest(p_token,'sha256'),'hex') and se.expires_at>now();
 if a.id is null then raise exception 'AUTH: セッション期限切れです'; end if;
 admin:=a.role='admin';
 if p_action='logout' then delete from pokeca_private.sessions where token_hash=encode(extensions.digest(p_token,'sha256'),'hex'); return '{}'::jsonb; end if;
 if p_action is null or jsonb_typeof(p_data) is distinct from 'object' then raise exception '操作が不正です'; end if;
 if p_action='create' then
  if not admin then raise exception '権限がありません'; end if;
  perform pg_advisory_xact_lock(774301);
  if exists(select 1 from pokeca_private.events where not archived) then raise exception '進行中の大会があります'; end if;
  title:=trim(p_data->>'title'); n:=(p_data->>'count')::int; nr:=(p_data->>'rounds')::int; minutes:=(p_data->>'minutes')::int;
  if title is null or length(title) not between 1 and 100 or n is null or n not between 2 and 20 or nr is null or nr not between 1 and 30 or minutes is null or minutes not between 1 and 180 or jsonb_typeof(p_data->'players') is distinct from 'array' or jsonb_array_length(p_data->'players')<>n then raise exception '大会設定が不正です'; end if;
  players:='[]'; i:=0; select array_agg(v order by random()) into seeds from generate_series(1,n) v;
  for p in select value from jsonb_array_elements(p_data->'players') loop
   i:=i+1; nm:=trim(p->>'name'); h:=lower(regexp_replace(trim(p->>'twitterId'),'^@',''));
   if nm is null or length(nm) not between 1 and 60 or h is null or h !~ '^[a-z0-9_]{1,15}$' then raise exception '名前・Twitter IDを確認してください'; end if;
   if exists(select 1 from jsonb_array_elements(players) z where z->>'twitterId'=h or z->>'name'=nm) then raise exception '名前またはTwitter IDが重複しています'; end if;
   pw:=encode(extensions.gen_random_bytes(8),'hex');
   insert into pokeca_private.accounts(role,handle,password_hash) values('player',h,extensions.crypt(pw,extensions.gen_salt('bf',10))) on conflict(role,handle) do update set password_hash=excluded.password_hash returning id into aid;
   delete from pokeca_private.sessions where account_id=aid;
   delete from pokeca_private.attempts where key='player:'||aid;
   players:=players||jsonb_build_array(jsonb_build_object('id',i,'accountId',aid,'name',nm,'twitterId',h,'seed',seeds[i],'deck','','logged',false,'dropped',false));
   creds:=creds||jsonb_build_array(jsonb_build_object('name',nm,'twitterId',h,'password',pw));
  end loop;
  s:=jsonb_build_object('phase','ready','settings',jsonb_build_object('title',title,'count',n,'rounds',nr,'minutes',minutes),'players',players,'rounds','[]'::jsonb,'timer',null);
  insert into pokeca_private.events(state) values(s) returning id into eventid;
  return jsonb_build_object('id',eventid,'credentials',creds);
 end if;
 if p_action='list' then
  select coalesce(jsonb_agg(jsonb_build_object('id',ev.id,'title',ev.state#>>'{settings,title}','phase',ev.state->>'phase','archived',ev.archived,'createdAt',ev.created_at) order by ev.archived,ev.id desc),'[]') into history
  from pokeca_private.events ev where admin or exists(select 1 from jsonb_array_elements(ev.state->'players') z where (z->>'accountId')::bigint=a.id);
  return jsonb_build_object('events',history,'role',a.role,'handle',a.handle);
 end if;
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
   select * into e from pokeca_private.events where id=eventid for update; s:=e.state; players:=s->'players'; rs:=s->'rounds';
   if s->>'phase' in ('ready','running') and not (players->(me-1)->>'logged')::boolean then
    s:=jsonb_set(s,array['players',(me-1)::text,'logged'],'true');
    update pokeca_private.events set state=s,revision=revision+1 where id=e.id returning revision into e.revision;
    players:=s->'players';
   end if;
  end if;
  visible:='[]';
  for p in select value from jsonb_array_elements(players) loop
   x:=(p->>'id')::int;
   if not admin then
    p:=p-'accountId'-'logged';
    if x<>me and not (s->>'phase'='finished' and exists(select 1 from jsonb_array_elements(rs) rr cross join lateral jsonb_array_elements(rr->'matches') mm where ((mm->>'a')::int=me and (mm->>'b')::int=x) or ((mm->>'b')::int=me and (mm->>'a')::int=x))) then p:=p-'deck'; end if;
   else p:=p-'accountId'; end if;
   visible:=visible||jsonb_build_array(p);
  end loop;
  return jsonb_build_object('state',jsonb_set(s,'{players}',visible),'revision',e.revision,'id',e.id,'me',me,'archived',e.archived,'serverNow',floor(extract(epoch from clock_timestamp())*1000)::bigint);
 end if;
 if e.archived then raise exception '保存済み大会は変更できません'; end if;
 if p_action='deck' then
  if not admin and s->>'phase'<>'ready' then raise exception '大会開始後は変更できません'; end if;
  if admin and s->>'phase' not in ('ready','running') then raise exception '大会終了後は変更できません'; end if;
  x:=case when admin then (p_data->>'player')::int else me end; dk:=trim(p_data->>'deck');
  if x is null or x not between 1 and n or dk is null or length(dk) not between 1 and 80 then raise exception 'デッキ名を入力してください'; end if;
  s:=jsonb_set(s,array['players',(x-1)::text,'deck'],to_jsonb(dk));
 elsif p_action='reissue' then
  if s->>'phase' not in ('ready','running') then raise exception '大会終了後は変更できません'; end if;
  if not admin then raise exception '権限がありません'; end if;
  x:=(p_data->>'player')::int; if x is null or x not between 1 and n then raise exception '参加者が不正です'; end if;
  p:=players->(x-1); aid:=(p->>'accountId')::bigint; pw:=encode(extensions.gen_random_bytes(8),'hex');
  update pokeca_private.accounts set password_hash=extensions.crypt(pw,extensions.gen_salt('bf',10)) where id=aid;
  delete from pokeca_private.sessions where account_id=aid;
  delete from pokeca_private.attempts where key='player:'||aid;
  s:=jsonb_set(s,array['players',(x-1)::text,'logged'],'false');
  creds:=jsonb_build_array(jsonb_build_object('name',p->>'name','twitterId',p->>'twitterId','password',pw));
 elsif p_action='report' or p_action='correct' then
  if s->>'phase'<>'running' then raise exception '大会開催中のみ登録できます'; end if;
  if p_action='correct' and not admin then raise exception '権限がありません'; end if;
  j:=(p_data->>'round')::int; k:=(p_data->>'table')::int;
  if j is null or j not between 1 and nr or k is null or k<1 or (p_action='report' and j<>nr) then raise exception '対象回戦が不正です'; end if;
  select (ord-1)::int,value into mi,m from jsonb_array_elements(rs->(j-1)->'matches') with ordinality as mm(value,ord) where (value->>'table')::int=k;
  if m is null or m->>'b' is null then raise exception '対戦がありません'; end if;
  if not admin and me not in ((m->>'a')::int,(m->>'b')::int) then raise exception '自分の対戦のみ登録できます'; end if;
  if p_action='report' and m->>'result' is not null then raise exception 'すでに結果登録済みです。再読込してください'; end if;
  -- Optimistic check for administrative correction only; ordinary simultaneous reports are first-wins.
  if p_action='correct' and (p_data->>'revision')::int is distinct from e.revision then raise exception '最新の結果を読み込んでください'; end if;
  res:=p_data->>'result'; sa:=(p_data->>'sideA')::int; sb:=(p_data->>'sideB')::int;
  if res is null or res not in ('a','b','draw') or sa is null or sa not between 0 and 6 or sb is null or sb not between 0 and 6 then raise exception '勝敗・双方の取得サイド0～6を入力してください'; end if;
  m:=m||jsonb_build_object('result',res,'sideA',sa,'sideB',sb,'reportedBy',case when admin then 'admin' else 'player' end);
  s:=jsonb_set(s,array['rounds',(j-1)::text,'matches',mi::text],m);
 else
  if not admin then raise exception '権限がありません'; end if;
  if (p_data->>'revision')::int is distinct from e.revision then raise exception '他の操作で更新されました。最新の画面で再実行してください'; end if;
  if p_action='cancel_ready' then
   if s->>'phase'<>'ready' then raise exception '開始前の大会のみ取消可能です'; end if;
   delete from pokeca_private.events where id=e.id;
   return jsonb_build_object('ok',true);
  elsif p_action='drop' then
   if s->>'phase' not in ('ready','running') then raise exception '変更できません'; end if;
   x:=(p_data->>'player')::int; if x is null or x not between 1 and n then raise exception '参加者が不正です'; end if;
   s:=jsonb_set(s,array['players',(x-1)::text,'dropped'],to_jsonb(coalesce((p_data->>'dropped')::boolean,true)));
  elsif p_action='next' then
   if s->>'phase' not in ('ready','running') or nr >= (s#>>'{settings,rounds}')::int then raise exception '次回戦を生成できません'; end if;
   if nr>0 and exists(select 1 from jsonb_array_elements(ms) z where z->>'result' is null) then raise exception '未登録の対戦があります'; end if;
   if nr=0 and exists(select 1 from jsonb_array_elements(players) z where not (z->>'dropped')::boolean and (not (z->>'logged')::boolean or coalesce(z->>'deck','')='')) and not coalesce((p_data->>'force')::boolean,false) then raise exception '未準備の参加者がいます'; end if;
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
    ms:=ms||jsonb_build_array(m);
   end loop;
   if cardinality(used)<>cardinality(active) or bye_count<>cardinality(active)%2 then raise exception '対戦表に過不足があります'; end if;
   s:=s||jsonb_build_object('phase','running','rounds',rs||jsonb_build_array(jsonb_build_object('number',nr+1,'matches',ms)),'timer',jsonb_build_object('running',false,'deadline',null,'remaining',(s#>>'{settings,minutes}')::bigint*60000));
  elsif p_action='timer' then
   if s->>'phase'<>'running' then raise exception '開催中のみ操作できます'; end if;
   remaining:=(s#>>'{timer,remaining}')::bigint;
   if (s#>>'{timer,running}')::boolean then remaining:=greatest(0,(s#>>'{timer,deadline}')::bigint-nowms); end if;
   if p_data->>'mode'='start' then s:=jsonb_set(s,'{timer}',jsonb_build_object('running',true,'deadline',nowms+remaining,'remaining',remaining));
   elsif p_data->>'mode'='pause' then s:=jsonb_set(s,'{timer}',jsonb_build_object('running',false,'deadline',null,'remaining',remaining));
   elsif p_data->>'mode'='reset' then s:=jsonb_set(s,'{timer}',jsonb_build_object('running',false,'deadline',null,'remaining',(s#>>'{settings,minutes}')::bigint*60000));
   else raise exception 'タイマー操作が不正です'; end if;
  elsif p_action='finish' then
   if s->>'phase'<>'running' or exists(select 1 from jsonb_array_elements(ms) z where z->>'result' is null) or (nr<>(s#>>'{settings,rounds}')::int and not (coalesce((p_data->>'early')::boolean,false) and (select count(*) from jsonb_array_elements(players) z where not (z->>'dropped')::boolean)<2)) then raise exception '全回戦の結果確定後に終了してください'; end if;
   s:=s||jsonb_build_object('phase','finished','timer',null);
  elsif p_action='archive' then
   if s->>'phase'<>'finished' then raise exception '終了済み大会のみ保存できます'; end if;
   update pokeca_private.events set archived=true,revision=revision+1 where id=e.id;
   return jsonb_build_object('ok',true);
  else raise exception '不明な操作'; end if;
 end if;
 update pokeca_private.events set state=s,revision=revision+1 where id=e.id returning revision into i;
 return jsonb_build_object('ok',true,'revision',i,'credentials',creds);
end $$;
revoke all on all functions in schema pokeca_private from public,pokeca_runtime;
revoke all on function public.pokeca_login(text,text,text) from public,pokeca_runtime;
revoke all on function public.pokeca_api(text,text,jsonb) from public,pokeca_runtime;
grant usage on schema public to pokeca_runtime;
grant execute on function public.pokeca_login(text,text,text) to pokeca_runtime;
grant execute on function public.pokeca_api(text,text,jsonb) to pokeca_runtime;
commit;

