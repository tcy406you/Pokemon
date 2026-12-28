-- Ver.3.10: pre-start settings and partial finish. No event rows are rewritten by migration.
begin;
select pg_advisory_xact_lock(774301);
create or replace function public.pokeca_api(p_token text,p_action text,p_data jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 a pokeca_private.accounts%rowtype; e pokeca_private.events%rowtype;
 s jsonb; players jsonb; rs jsonb; r jsonb; ms jsonb; m jsonb; p jsonb; q jsonb; item jsonb; visible jsonb; history jsonb;
 me int; i int; j int; k int; ri int; mi int; n int; nr int; minutes int; aid bigint; eventid bigint;
 title text; eventmode text; h text; nm text; pw text; dk text; dc text; deckid bigint; res text; sa int; sb int; ids int[]; active int[]; used int[]; seeds int[]; bye_count int; tbl int; x int; y int; creds jsonb:='[]';
 cal pokeca_private.scheduled_events%rowtype; reply pokeca_private.event_responses%rowtype; sid bigint; starts timestamptz; ends timestamptz; month_start date; loc text; items text; eligibility text; prohibitions text; disclaimer text; status text; selected_players jsonb; snapshot jsonb; fee_amount integer;
 admin boolean; found_me boolean; deadline bigint; remaining bigint; nowms bigint:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
begin
 if p_token is null or p_token !~ '^[0-9a-f]{64}$' then raise exception 'AUTH: ログインしてください'; end if;
 select ac.* into a from pokeca_private.accounts ac join pokeca_private.sessions se on se.account_id=ac.id where se.token_hash=encode(extensions.digest(p_token,'sha256'),'hex') and se.expires_at>now();
 if a.id is null or a.password_setup_required then raise exception 'AUTH: セッション期限切れです'; end if;
 admin:=a.role='admin';
 if (admin and p_action not in ('list','get','users','audit','analysis','deck_history','logout','schedule_list','schedule_get')) or p_action='schedule_rsvp' then perform pg_advisory_xact_lock(774301); end if;
 if p_action='logout' then delete from pokeca_private.sessions where token_hash=encode(extensions.digest(p_token,'sha256'),'hex'); return '{}'::jsonb; end if;
 if p_action is null or jsonb_typeof(p_data) is distinct from 'object' then raise exception '操作が不正です'; end if;
 if p_action in ('schedule_list','schedule_get','schedule_save','schedule_cancel','schedule_rsvp','user_invite') then
  if p_action='user_invite' then
   if not admin then raise exception '権限がありません'; end if;
   nm:=trim(p_data->>'name'); h:=lower(regexp_replace(trim(p_data->>'twitterId'),'^@',''));
   if nm is null or length(nm) not between 1 and 60 or h is null or h !~ '^[a-z0-9_]{1,15}$' then raise exception '名前・Twitter IDを確認してください'; end if;
   if exists(select 1 from pokeca_private.accounts where role='player' and handle=h) then raise exception '登録済みユーザーです'; end if;
   pw:=encode(extensions.gen_random_bytes(16),'hex');
   insert into pokeca_private.accounts(role,handle,password_hash,display_name,password_setup_required,setup_expires_at) values('player',h,extensions.crypt(pw,extensions.gen_salt('bf',10)),nm,true,now()+interval '7 days') returning id into aid;
   perform pokeca_private.log_action(a.id,p_action,null,aid);
   return jsonb_build_object('credentials',jsonb_build_array(jsonb_build_object('name',nm,'twitterId',h,'password',pw)));
  end if;
  if p_action='schedule_list' then
   if coalesce(p_data->>'month','') !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' then raise exception '年月を確認してください'; end if;
   month_start:=((p_data->>'month')||'-01')::date;
   select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'title',c.title,'startAt',c.start_at,'endAt',c.end_at,'location',c.location,'feeYen',c.fee_yen,'cancelled',c.cancelled,'tournamentId',c.tournament_id,'status',case when r.status='yes' and r.terms_revision<>c.revision then 'reconfirm' else coalesce(r.status,'unanswered') end) order by c.start_at,c.id),'[]') into history
   from pokeca_private.scheduled_events c left join pokeca_private.event_responses r on r.schedule_id=c.id and r.account_id=a.id
   where c.start_at<((month_start+interval '1 month')::timestamp at time zone 'Asia/Tokyo') and c.end_at>(month_start::timestamp at time zone 'Asia/Tokyo');
   return jsonb_build_object('events',history,'serverNow',nowms);
  end if;
  sid:=(p_data->>'scheduleId')::bigint;
  if p_action='schedule_save' then
   if not admin then raise exception '権限がありません'; end if;
   title:=trim(p_data->>'title'); loc:=trim(p_data->>'location');
   -- Fixed terms are authoritative on the server, not accepted from the request.
   items:=$items$レギュレーションに沿った60枚デッキ
ダメカン（ダメージカウンター）
各種マーカー
ポケモンコイン
スマートフォン$items$;
   eligibility:=$terms$- 開催日時点で満18歳以上の方（高校生以下は参加不可）
- 事前に参加申込みをされている方
- 他の参加者を尊重し、良識ある行動ができる方
- 本交流会の注意事項および運営ルールに同意いただける方

初心者・経験者問わず、どなたでも歓迎いたします。$terms$;
   prohibitions:=$terms$- 暴言、煽り、威圧的な言動
- 不正行為および対戦相手への過度な指摘
- ハラスメント行為
- 出会い目的での参加や執拗な連絡先交換の要求
- 宗教・ビジネス等への勧誘行為
- カードの売買・交換および金銭の貸し借り
- 他の参加者の無断撮影・SNSへの無断投稿
- その他、交流会の趣旨に反する行為$terms$;
   disclaimer:=$terms$- 年齢確認のため、身分証明書の提示をお願いする場合がございます。
- 貴重品やカード類は各自で管理をお願いいたします。
- 参加者間でトラブルが発生した場合は、速やかに運営までご相談ください。
- 規約違反や迷惑行為が確認された場合、参加のお断り、途中退場、今後の参加制限等の対応を行う場合がございます。$terms$;
   if p_data->'feeEnabled' is distinct from 'true'::jsonb and p_data->'feeEnabled' is distinct from 'false'::jsonb then raise exception '参加費の有無を選択してください'; end if;
   if p_data->'feeEnabled'='true'::jsonb then
    if jsonb_typeof(p_data->'feeYen') is distinct from 'number' or coalesce(p_data->>'feeYen','') !~ '^[1-9][0-9]{0,6}$' then raise exception '参加費は1～1000000円の整数で入力してください'; end if;
    fee_amount:=(p_data->>'feeYen')::int;
    if fee_amount>1000000 then raise exception '参加費は1～1000000円の整数で入力してください'; end if;
   else
    if p_data?'feeYen' and p_data->'feeYen' not in ('0'::jsonb,'null'::jsonb) then raise exception '参加費なしの場合は金額を入力しないでください'; end if;
    fee_amount:=0;
   end if;
   if title is null or length(title) not between 1 and 100 or loc is null or length(loc) not between 1 and 300 or items is null or length(items) not between 1 and 2000 or eligibility is null or length(eligibility) not between 1 and 2000 or prohibitions is null or length(prohibitions) not between 1 and 2000 or disclaimer is null or length(disclaimer) not between 1 and 2000 then raise exception 'イベント名・場所・持ち物・参加資格・禁止事項・注意事項を入力してください'; end if;
   if coalesce(p_data->>'startAt','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}$' or coalesce(p_data->>'endAt','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}$' then raise exception '開催日時を入力してください'; end if;
   starts:=(p_data->>'startAt')::timestamp at time zone 'Asia/Tokyo'; ends:=(p_data->>'endAt')::timestamp at time zone 'Asia/Tokyo';
   if starts<=now() or ends<=starts or ends-starts>interval '7 days' then raise exception '未来の開催日時・終了日時を確認してください'; end if;
   if sid is null then
    insert into pokeca_private.scheduled_events(title,location,start_at,end_at,items,eligibility,prohibitions,disclaimer,fee_yen) values(title,loc,starts,ends,items,eligibility,prohibitions,disclaimer,fee_amount) returning id into sid;
   else
    select * into cal from pokeca_private.scheduled_events where id=sid for update;
    if not found or cal.cancelled or cal.tournament_id is not null or cal.start_at<=now() or cal.revision is distinct from (p_data->>'revision')::int then raise exception '編集できません。最新情報を確認してください'; end if;
    if row(cal.title,cal.location,cal.start_at,cal.end_at,cal.items,cal.eligibility,cal.prohibitions,cal.disclaimer,cal.fee_yen) is distinct from row(title,loc,starts,ends,items,eligibility,prohibitions,disclaimer,fee_amount) then
     update pokeca_private.scheduled_events set (title,location,start_at,end_at,items,eligibility,prohibitions,disclaimer,fee_yen,revision)=(trim(p_data->>'title'),loc,starts,ends,$items$レギュレーションに沿った60枚デッキ
ダメカン（ダメージカウンター）
各種マーカー
ポケモンコイン
スマートフォン$items$,$terms$- 開催日時点で満18歳以上の方（高校生以下は参加不可）
- 事前に参加申込みをされている方
- 他の参加者を尊重し、良識ある行動ができる方
- 本交流会の注意事項および運営ルールに同意いただける方

初心者・経験者問わず、どなたでも歓迎いたします。$terms$,$terms$- 暴言、煽り、威圧的な言動
- 不正行為および対戦相手への過度な指摘
- ハラスメント行為
- 出会い目的での参加や執拗な連絡先交換の要求
- 宗教・ビジネス等への勧誘行為
- カードの売買・交換および金銭の貸し借り
- 他の参加者の無断撮影・SNSへの無断投稿
- その他、交流会の趣旨に反する行為$terms$,$terms$- 年齢確認のため、身分証明書の提示をお願いする場合がございます。
- 貴重品やカード類は各自で管理をお願いいたします。
- 参加者間でトラブルが発生した場合は、速やかに運営までご相談ください。
- 規約違反や迷惑行為が確認された場合、参加のお断り、途中退場、今後の参加制限等の対応を行う場合がございます。$terms$,fee_amount,revision+1) where id=sid;
    end if;
   end if;
   perform pokeca_private.log_action(a.id,p_action,null,null,jsonb_build_object('scheduleId',sid));
   return jsonb_build_object('id',sid);
  end if;
  if sid is null then raise exception 'イベントを選択してください'; end if;
  if p_action='schedule_get' then select * into cal from pokeca_private.scheduled_events where id=sid;
  else select * into cal from pokeca_private.scheduled_events where id=sid for update; end if;
  if not found then raise exception 'イベントがありません'; end if;
  if p_action='schedule_get' then
   select * into reply from pokeca_private.event_responses where schedule_id=sid and account_id=a.id;
   history:='[]'::jsonb;
   if admin then
    select coalesce(jsonb_agg(jsonb_build_object('name',coalesce(ac.display_name,ac.handle),'twitterId',ac.handle,'status',case when r.status='yes' and r.terms_revision<>cal.revision then 'reconfirm' else r.status end,'agreedAt',r.agreed_at,'respondedAt',r.responded_at,'termsRevision',r.terms_revision,'registered',exists(select 1 from pokeca_private.events ev cross join lateral jsonb_array_elements(ev.state->'players') pl where ev.id=cal.tournament_id and (pl->>'accountId')::bigint=ac.id)) order by ac.handle),'[]') into history
    from pokeca_private.event_responses r join pokeca_private.accounts ac on ac.id=r.account_id where r.schedule_id=sid;
   end if;
   return jsonb_build_object('event',jsonb_build_object('id',cal.id,'title',cal.title,'location',cal.location,'startAt',cal.start_at,'endAt',cal.end_at,'items',cal.items,'eligibility',cal.eligibility,'prohibitions',cal.prohibitions,'disclaimer',cal.disclaimer,'feeYen',cal.fee_yen,'revision',cal.revision,'cancelled',cal.cancelled,'tournamentId',cal.tournament_id,'open',not cal.cancelled and ((cal.tournament_id is null and cal.start_at>now()) or exists(select 1 from pokeca_private.events ev where ev.id=cal.tournament_id and not ev.archived and ((ev.state->>'phase'='ready' and cal.start_at>now()) or (ev.state->>'phase'='running' and cal.end_at>now() and jsonb_array_length(ev.state->'rounds')<(ev.state#>>'{settings,rounds}')::int and not exists(select 1 from jsonb_array_elements(ev.state->'players') pl where (pl->>'accountId')::bigint=a.id))))),'status',case when reply.status='yes' and reply.terms_revision<>cal.revision then 'reconfirm' else coalesce(reply.status,'unanswered') end,'agreedAt',reply.agreed_at),'responses',history);
  end if;
  if cal.cancelled or cal.revision is distinct from (p_data->>'revision')::int then raise exception '受付終了または内容が変更されました。最新情報を確認してください'; end if;
  if p_action='schedule_cancel' then
   if not admin then raise exception '権限がありません'; end if;
   if cal.tournament_id is not null or cal.start_at<=now() then raise exception '大会登録後・開催後はイベント中止できません'; end if;
   update pokeca_private.scheduled_events set cancelled=true,revision=revision+1 where id=sid;
   perform pokeca_private.log_action(a.id,p_action,null,null,jsonb_build_object('scheduleId',sid));
   return jsonb_build_object('ok',true);
  end if;
  if admin then raise exception '権限がありません'; end if;
  -- Serialize the per-event response and account deletion; no participant identities returned.
  status:=p_data->>'status';
  if status is null or status not in ('yes','no') then raise exception '出欠を選択してください'; end if;
  if cal.tournament_id is null then
   if cal.start_at<=now() then raise exception '受付終了です'; end if;
  else
   select * into e from pokeca_private.events where id=cal.tournament_id for update;
   if not found or e.archived then raise exception '受付終了です'; end if;
   s:=e.state; players:=s->'players'; nr:=jsonb_array_length(s->'rounds');
   select (pl->>'id')::int into me from jsonb_array_elements(players) pl where (pl->>'accountId')::bigint=a.id;
   if not ((s->>'phase'='ready' and nr=0 and cal.start_at>now()) or (s->>'phase'='running' and nr<(s#>>'{settings,rounds}')::int and cal.end_at>now() and me is null)) then raise exception '受付終了です。大会登録済みの方は主催者に連絡してください'; end if;
   if status='no' and me is not null then
    -- Participant withdrawal before the first pairing; preserve the account, library and past events.
    select coalesce(jsonb_agg(z||jsonb_build_object('id',new_id) order by new_id),'[]') into visible from (select z,row_number() over(order by ord) new_id from jsonb_array_elements(players) with ordinality pl(z,ord) where ord<>me) zz;
    s:=jsonb_set(jsonb_set(s,'{players}',visible),'{settings,count}',to_jsonb(jsonb_array_length(visible)))||jsonb_build_object('rosterChanged',true);
    update pokeca_private.events set state=s,revision=revision+1 where id=e.id;
    perform pokeca_private.log_action(a.id,'schedule_withdraw',e.id,a.id,jsonb_build_object('scheduleId',sid));
   end if;
  end if;
  if status='yes' then
   if p_data->'consent' is distinct from 'true'::jsonb or (cal.fee_yen is not null and p_data->'confirmed' is distinct from 'true'::jsonb) then raise exception '参加資格・禁止事項・注意事項への同意が必要です'; end if;
   if not exists(select 1 from pokeca_private.event_responses r where r.schedule_id=sid and r.account_id=a.id and r.status='yes' and r.terms_revision=cal.revision) and (select count(*) from pokeca_private.event_responses r where r.schedule_id=sid and r.status='yes' and r.terms_revision=cal.revision)>=32 then raise exception '参加希望者が上限32名に達しています'; end if;
   snapshot:=jsonb_build_object('title',cal.title,'location',cal.location,'startAt',cal.start_at,'endAt',cal.end_at,'items',cal.items,'eligibility',cal.eligibility,'prohibitions',cal.prohibitions,'disclaimer',cal.disclaimer,'feeYen',cal.fee_yen);
   insert into pokeca_private.event_responses(schedule_id,account_id,status,terms_revision,agreed_at,consent_snapshot,responded_at) values(sid,a.id,'yes',cal.revision,now(),snapshot,now()) on conflict(schedule_id,account_id) do update set status='yes',terms_revision=excluded.terms_revision,agreed_at=excluded.agreed_at,consent_snapshot=excluded.consent_snapshot,responded_at=excluded.responded_at;
  else
   insert into pokeca_private.event_responses(schedule_id,account_id,status,responded_at) values(sid,a.id,'no',now()) on conflict(schedule_id,account_id) do update set status='no',responded_at=excluded.responded_at;
  end if;
  return jsonb_build_object('ok',true);
 end if;
 if p_action='create' then
  if not admin then raise exception '権限がありません'; end if;
  perform pg_advisory_xact_lock(774301);
  if exists(select 1 from pokeca_private.events where not archived) then raise exception '進行中の大会があります'; end if;
  sid:=(p_data->>'scheduleId')::bigint;
  title:=trim(p_data->>'title'); n:=(p_data->>'count')::int; nr:=(p_data->>'rounds')::int; minutes:=(p_data->>'minutes')::int;
  selected_players:=p_data->'players';
  if sid is not null then
   select * into cal from pokeca_private.scheduled_events where id=sid for update;
   if not found or cal.cancelled or cal.tournament_id is not null or cal.end_at<=now() or cal.revision is distinct from (p_data->>'scheduleRevision')::int then raise exception '大会化できないイベントです。最新情報を確認してください'; end if;
   select coalesce(jsonb_agg(jsonb_build_object('name',coalesce(ac.display_name,ac.handle),'twitterId',ac.handle) order by ac.handle),'[]') into selected_players from pokeca_private.event_responses r join pokeca_private.accounts ac on ac.id=r.account_id where r.schedule_id=sid and r.status='yes' and r.terms_revision=cal.revision;
   title:=cal.title; n:=jsonb_array_length(selected_players);
  end if;
  if title is null or length(title) not between 1 and 100 or n is null or n not between 2 and 32 or nr is null or nr not between 1 and 30 or minutes is null or minutes not between 1 and 180 or jsonb_typeof(selected_players) is distinct from 'array' or jsonb_array_length(selected_players)<>n then raise exception '大会設定が不正です'; end if;
  eventmode:=coalesce(p_data->>'mode','swiss'); if eventmode not in ('swiss','casual') then raise exception '開催形式が不正です'; end if;
  players:='[]'; i:=0; select array_agg(v order by random()) into seeds from generate_series(1,n) v;
  for p in select value from jsonb_array_elements(selected_players) loop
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
  if sid is not null then update pokeca_private.scheduled_events set tournament_id=eventid where id=sid; end if;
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
   select (z->>'id')::int into me from jsonb_array_elements(players) z where (z->>'accountId')::bigint=a.id;
   if me is null then raise exception '権限がありません'; end if;
   if s->>'phase' in ('ready','running') and not (players->(me-1)->>'logged')::boolean then
    s:=jsonb_set(s,array['players',(me-1)::text,'logged'],'true');
    update pokeca_private.events set state=s,revision=revision+1 where id=e.id returning revision into e.revision;
    players:=s->'players';
   end if;
  end if;
  if (p_data->>'knownRevision')::int=e.revision then return jsonb_build_object('unchanged',true,'revision',e.revision,'id',e.id,'serverNow',floor(extract(epoch from clock_timestamp())*1000)::bigint); end if;
  if not admin then
   -- Keep own per-match deck; reveal the opponent's snapshot only after completion, never unrelated matches.
   select coalesce(jsonb_agg(rr || jsonb_build_object('matches',(select coalesce(jsonb_agg((mm-'deckA'-'deckB'-'codeA'-'codeB') || case when mm->>'a'=me::text or (s->>'phase'='finished' and mm->>'result' is not null and mm->>'b'=me::text) then (case when mm?'deckA' then jsonb_build_object('deckA',mm->'deckA') else '{}'::jsonb end)||(case when mm?'codeA' then jsonb_build_object('codeA',mm->'codeA') else '{}'::jsonb end) else '{}'::jsonb end || case when mm->>'b'=me::text or (s->>'phase'='finished' and mm->>'result' is not null and mm->>'a'=me::text) then (case when mm?'deckB' then jsonb_build_object('deckB',mm->'deckB') else '{}'::jsonb end)||(case when mm?'codeB' then jsonb_build_object('codeB',mm->'codeB') else '{}'::jsonb end) else '{}'::jsonb end order by mo),'[]'::jsonb) from jsonb_array_elements(rr->'matches') with ordinality as mt(mm,mo))) order by ro),'[]'::jsonb) into rs from jsonb_array_elements(s->'rounds') with ordinality as rt(rr,ro);
   s:=jsonb_set(s,'{rounds}',rs);
  end if;
  visible:='[]';
  for p in select value from jsonb_array_elements(players) loop
   x:=(p->>'id')::int;
   if not admin then
    p:=p-'accountId'-'logged'; if x<>me then p:=p-'deckCode'; end if;
    if x<>me and (s#>>'{settings,mode}'='casual' or not (s->>'phase'='finished' and exists(select 1 from jsonb_array_elements(rs) rr cross join lateral jsonb_array_elements(rr->'matches') mm where mm->>'result' is not null and (((mm->>'a')::int=me and (mm->>'b')::int=x) or ((mm->>'b')::int=me and (mm->>'a')::int=x))))) then p:=p-'deck'; end if;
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
  if admin and s?'rosterChanged' and (p_data->>'revision')::int is distinct from e.revision then raise exception '最新情報を取得してください'; end if;
  x:=case when admin then (p_data->>'player')::int else me end; dk:=trim(p_data->>'deck');
  if x is null or x not between 1 and n or dk is null or length(dk) not between 1 and 80 then raise exception 'デッキ名を入力してください'; end if;
  dc:=case when p_data?'deckCode' then coalesce(trim(p_data->>'deckCode'),'') else coalesce(players->(x-1)->>'deckCode','') end;
  if dc<>'' and dc !~ '^[A-Za-z0-9]{6}(-[A-Za-z0-9]{6}){2}$' then raise exception 'デッキコード形式が不正です'; end if;
  if s->>'phase' not in ('ready','running') then raise exception '大会終了後は変更できません'; end if;
  -- A late entrant may register before their first scheduled pairing, even during the current match.
  if s->>'phase'='running' and coalesce((players->(x-1)->>'joinRound')::int,1)=nr+1 and not coalesce((players->(x-1)->>'dropped')::boolean,false) and nr < (s#>>'{settings,rounds}')::int then
   if (p_data->>'round')::int is distinct from nr then raise exception '最新情報を取得してから登録してください'; end if;
  -- Recovery for an old forced-start event: initial registration only, before any first-round play.
  elsif s->>'phase'='running' and nr=1 and coalesce(trim(players->(x-1)->>'deck'),'')='' and not coalesce((players->(x-1)->>'dropped')::boolean,false) and r->>'pairLocked'='false' and s#>>'{timer,running}'='false' and not exists(select 1 from jsonb_array_elements(ms) z where z->>'result' in ('a','b','draw')) then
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
  if admin and s?'rosterChanged' and (p_data->>'revision')::int is distinct from e.revision then raise exception '最新情報を取得してください'; end if;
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
  elsif p_action='update_settings' then
   if s->>'phase'<>'ready' or nr<>0 then raise exception '大会開始前のみ設定を変更できます'; end if;
   if jsonb_typeof(p_data->'rounds') is distinct from 'number' or jsonb_typeof(p_data->'minutes') is distinct from 'number' or (p_data->>'rounds') !~ '^[0-9]{1,2}
   if s->>'phase'<>'ready' or nr<>0 then raise exception '開催前のみ参加取消できます'; end if;
   x:=(p_data->>'player')::int; if x is null or x not between 1 and n then raise exception '参加者が不正です'; end if;
   aid:=(players->(x-1)->>'accountId')::bigint;
   select coalesce(jsonb_agg(z||jsonb_build_object('id',new_id) order by new_id),'[]') into visible from (select z,row_number() over(order by ord) new_id from jsonb_array_elements(players) with ordinality p(z,ord) where ord<>x) zz;
   s:=jsonb_set(jsonb_set(s,'{players}',visible),'{settings,count}',to_jsonb(n-1))||jsonb_build_object('rosterChanged',true);
   update pokeca_private.event_responses er set status='no',responded_at=now() from pokeca_private.scheduled_events ce where ce.tournament_id=e.id and er.schedule_id=ce.id and er.account_id=aid;
  elsif p_action='add_player' then
   if s->>'phase' not in ('ready','running') or nr >= (s#>>'{settings,rounds}')::int then raise exception '追加参加できる回戦がありません'; end if;
   if n>=32 then raise exception '参加者は最大32名です（棄権者を含む）'; end if;
   nm:=trim(p_data->>'name'); h:=lower(regexp_replace(trim(p_data->>'twitterId'),'^@',''));
   if nm is null or length(nm) not between 1 and 60 or h is null or h !~ '^[a-z0-9_]{1,15}$' then raise exception '名前・Twitter IDを確認してください'; end if;
   if exists(select 1 from jsonb_array_elements(players) z where z->>'twitterId'=h or z->>'name'=nm) then raise exception '名前またはTwitter IDが重複しています'; end if;
   aid:=null; pw:=null;
   select id into aid from pokeca_private.accounts where role='player' and handle=h;
   if aid is null then
    pw:=encode(extensions.gen_random_bytes(16),'hex');
    insert into pokeca_private.accounts(role,handle,password_hash,display_name,password_setup_required,setup_expires_at) values('player',h,extensions.crypt(pw,extensions.gen_salt('bf',10)),nm,true,now()+interval '7 days') returning id into aid;
    creds:=jsonb_build_array(jsonb_build_object('name',nm,'twitterId',h,'password',pw));
   end if;
   if exists(select 1 from jsonb_array_elements(players) z where (z->>'accountId')::bigint=aid) then raise exception '登録済みの参加者です'; end if;
   if exists(select 1 from pokeca_private.scheduled_events ce where ce.tournament_id=e.id and not exists(select 1 from pokeca_private.event_responses er where er.schedule_id=ce.id and er.account_id=aid and er.status='yes' and er.terms_revision=ce.revision)) then raise exception 'イベントで参加資格等への同意が必要です'; end if;
   -- Append only. Player ids are positional; never renumber or rewrite old rounds.
   x:=n+1;
   select coalesce(max((z->>'seed')::int),0)+1 into y from jsonb_array_elements(players) z;
   s:=jsonb_set(jsonb_set(s,'{players}',players||jsonb_build_array(jsonb_build_object('id',x,'accountId',aid,'name',nm,'twitterId',h,'seed',y,'deck','','logged',false,'dropped',false,'joinRound',nr+1))),'{settings,count}',to_jsonb(x));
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
   if exists(select 1 from jsonb_array_elements(players) z where not (z->>'dropped')::boolean and coalesce((z->>'joinRound')::int,1)<=nr+1 and coalesce(trim(z->>'deck'),'')='') then raise exception '参加者全員の使用デッキを登録してから対戦表を生成してください'; end if;
   select array_agg((z->>'id')::int order by (z->>'id')::int) into active from jsonb_array_elements(players) z where not (z->>'dropped')::boolean and coalesce((z->>'joinRound')::int,1)<=nr+1;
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
   if p_data->>'mode'='start' and nr=1 and exists(select 1 from jsonb_array_elements(players) z where not (z->>'dropped')::boolean and coalesce((z->>'joinRound')::int,1)<=nr and coalesce(trim(z->>'deck'),'')='') then raise exception '未登録の使用デッキがあります'; end if;
   if p_data->>'mode'='start' then s:=jsonb_set(s,'{timer}',jsonb_build_object('running',true,'deadline',nowms+remaining,'remaining',remaining)); s:=jsonb_set(s,array['rounds',ri::text,'pairLocked'],'true',true);
   elsif p_data->>'mode'='pause' then s:=jsonb_set(s,'{timer}',jsonb_build_object('running',false,'deadline',null,'remaining',remaining));
   elsif p_data->>'mode'='reset' then s:=jsonb_set(s,'{timer}',jsonb_build_object('running',false,'deadline',null,'remaining',(s#>>'{settings,minutes}')::bigint*60000));
   else raise exception 'タイマー操作が不正です'; end if;
  elsif p_action='finish' then
   if s->>'phase'<>'running' or nr=0 then raise exception '開催中の大会のみ終了できます'; end if;
   if not coalesce(p_data->'partial'='true'::jsonb,false) and (exists(select 1 from jsonb_array_elements(ms) z where z->>'result' is null) or (nr<>(s#>>'{settings,rounds}')::int and not (coalesce((p_data->>'early')::boolean,false) and (select count(*) from jsonb_array_elements(players) z where not (z->>'dropped')::boolean)<2))) then raise exception '全回戦の結果確定後に終了してください'; end if;
   s:=s||jsonb_build_object('phase','finished','timer',null,'endedEarly',nr<>(s#>>'{settings,rounds}')::int or exists(select 1 from jsonb_array_elements(ms) z where z->>'result' is null));
  elsif p_action='archive' then
   if s->>'phase'<>'finished' then raise exception '終了済み大会のみ保存できます'; end if;
   perform pokeca_private.log_action(a.id,p_action,e.id,null);
   update pokeca_private.events set archived=true,revision=revision+1 where id=e.id;
   return jsonb_build_object('ok',true);
  else raise exception '不明な操作'; end if;
 end if;
 update pokeca_private.events set state=s,revision=revision+1 where id=e.id returning revision into i;
 if admin then perform pokeca_private.log_action(a.id,p_action,e.id,case when p_action in ('add_player','remove_player') then aid when p_action in ('reissue','deck','drop') then (players->(x-1)->>'accountId')::bigint else null end,case when p_action in ('report','correct') then jsonb_build_object('round',j,'table',k,'result',res) when p_action in ('next','repair') then jsonb_build_object('round',nr+1) when p_action='update_settings' then jsonb_build_object('rounds',j,'minutes',minutes) when p_action='finish' then jsonb_build_object('endedEarly',s->'endedEarly','round',nr) else '{}'::jsonb end); end if;
 return jsonb_build_object('ok',true,'revision',i,'credentials',creds);
end $$;

revoke all on function public.pokeca_api(text,text,jsonb) from public,pokeca_runtime;
grant execute on function public.pokeca_api(text,text,jsonb) to pokeca_runtime;
commit;
 or (p_data->>'minutes') !~ '^[0-9]{1,3}
   if s->>'phase'<>'ready' or nr<>0 then raise exception '開催前のみ参加取消できます'; end if;
   x:=(p_data->>'player')::int; if x is null or x not between 1 and n then raise exception '参加者が不正です'; end if;
   aid:=(players->(x-1)->>'accountId')::bigint;
   select coalesce(jsonb_agg(z||jsonb_build_object('id',new_id) order by new_id),'[]') into visible from (select z,row_number() over(order by ord) new_id from jsonb_array_elements(players) with ordinality p(z,ord) where ord<>x) zz;
   s:=jsonb_set(jsonb_set(s,'{players}',visible),'{settings,count}',to_jsonb(n-1))||jsonb_build_object('rosterChanged',true);
   update pokeca_private.event_responses er set status='no',responded_at=now() from pokeca_private.scheduled_events ce where ce.tournament_id=e.id and er.schedule_id=ce.id and er.account_id=aid;
  elsif p_action='add_player' then
   if s->>'phase' not in ('ready','running') or nr >= (s#>>'{settings,rounds}')::int then raise exception '追加参加できる回戦がありません'; end if;
   if n>=32 then raise exception '参加者は最大32名です（棄権者を含む）'; end if;
   nm:=trim(p_data->>'name'); h:=lower(regexp_replace(trim(p_data->>'twitterId'),'^@',''));
   if nm is null or length(nm) not between 1 and 60 or h is null or h !~ '^[a-z0-9_]{1,15}$' then raise exception '名前・Twitter IDを確認してください'; end if;
   if exists(select 1 from jsonb_array_elements(players) z where z->>'twitterId'=h or z->>'name'=nm) then raise exception '名前またはTwitter IDが重複しています'; end if;
   aid:=null; pw:=null;
   select id into aid from pokeca_private.accounts where role='player' and handle=h;
   if aid is null then
    pw:=encode(extensions.gen_random_bytes(16),'hex');
    insert into pokeca_private.accounts(role,handle,password_hash,display_name,password_setup_required,setup_expires_at) values('player',h,extensions.crypt(pw,extensions.gen_salt('bf',10)),nm,true,now()+interval '7 days') returning id into aid;
    creds:=jsonb_build_array(jsonb_build_object('name',nm,'twitterId',h,'password',pw));
   end if;
   if exists(select 1 from jsonb_array_elements(players) z where (z->>'accountId')::bigint=aid) then raise exception '登録済みの参加者です'; end if;
   if exists(select 1 from pokeca_private.scheduled_events ce where ce.tournament_id=e.id and not exists(select 1 from pokeca_private.event_responses er where er.schedule_id=ce.id and er.account_id=aid and er.status='yes' and er.terms_revision=ce.revision)) then raise exception 'イベントで参加資格等への同意が必要です'; end if;
   -- Append only. Player ids are positional; never renumber or rewrite old rounds.
   x:=n+1;
   select coalesce(max((z->>'seed')::int),0)+1 into y from jsonb_array_elements(players) z;
   s:=jsonb_set(jsonb_set(s,'{players}',players||jsonb_build_array(jsonb_build_object('id',x,'accountId',aid,'name',nm,'twitterId',h,'seed',y,'deck','','logged',false,'dropped',false,'joinRound',nr+1))),'{settings,count}',to_jsonb(x));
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
   if exists(select 1 from jsonb_array_elements(players) z where not (z->>'dropped')::boolean and coalesce((z->>'joinRound')::int,1)<=nr+1 and coalesce(trim(z->>'deck'),'')='') then raise exception '参加者全員の使用デッキを登録してから対戦表を生成してください'; end if;
   select array_agg((z->>'id')::int order by (z->>'id')::int) into active from jsonb_array_elements(players) z where not (z->>'dropped')::boolean and coalesce((z->>'joinRound')::int,1)<=nr+1;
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
   if p_data->>'mode'='start' and nr=1 and exists(select 1 from jsonb_array_elements(players) z where not (z->>'dropped')::boolean and coalesce((z->>'joinRound')::int,1)<=nr and coalesce(trim(z->>'deck'),'')='') then raise exception '未登録の使用デッキがあります'; end if;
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
 if admin then perform pokeca_private.log_action(a.id,p_action,e.id,case when p_action in ('add_player','remove_player') then aid when p_action in ('reissue','deck','drop') then (players->(x-1)->>'accountId')::bigint else null end,case when p_action in ('report','correct') then jsonb_build_object('round',j,'table',k,'result',res) when p_action in ('next','repair') then jsonb_build_object('round',nr+1) else '{}'::jsonb end); end if;
 return jsonb_build_object('ok',true,'revision',i,'credentials',creds);
end $$;

revoke all on function public.pokeca_api(text,text,jsonb) from public,pokeca_runtime;
grant execute on function public.pokeca_api(text,text,jsonb) to pokeca_runtime;
commit;
 then raise exception '対戦回数と対戦時間を整数で入力してください'; end if;
   j:=(p_data->>'rounds')::int; minutes:=(p_data->>'minutes')::int;
   if j not between 1 and 30 or minutes not between 1 and 180 then raise exception '対戦回数1～30、対戦時間1～180分で入力してください'; end if;
   s:=jsonb_set(jsonb_set(s,'{settings,rounds}',to_jsonb(j)),'{settings,minutes}',to_jsonb(minutes));
  elsif p_action='remove_player' then
   if s->>'phase'<>'ready' or nr<>0 then raise exception '開催前のみ参加取消できます'; end if;
   x:=(p_data->>'player')::int; if x is null or x not between 1 and n then raise exception '参加者が不正です'; end if;
   aid:=(players->(x-1)->>'accountId')::bigint;
   select coalesce(jsonb_agg(z||jsonb_build_object('id',new_id) order by new_id),'[]') into visible from (select z,row_number() over(order by ord) new_id from jsonb_array_elements(players) with ordinality p(z,ord) where ord<>x) zz;
   s:=jsonb_set(jsonb_set(s,'{players}',visible),'{settings,count}',to_jsonb(n-1))||jsonb_build_object('rosterChanged',true);
   update pokeca_private.event_responses er set status='no',responded_at=now() from pokeca_private.scheduled_events ce where ce.tournament_id=e.id and er.schedule_id=ce.id and er.account_id=aid;
  elsif p_action='add_player' then
   if s->>'phase' not in ('ready','running') or nr >= (s#>>'{settings,rounds}')::int then raise exception '追加参加できる回戦がありません'; end if;
   if n>=32 then raise exception '参加者は最大32名です（棄権者を含む）'; end if;
   nm:=trim(p_data->>'name'); h:=lower(regexp_replace(trim(p_data->>'twitterId'),'^@',''));
   if nm is null or length(nm) not between 1 and 60 or h is null or h !~ '^[a-z0-9_]{1,15}$' then raise exception '名前・Twitter IDを確認してください'; end if;
   if exists(select 1 from jsonb_array_elements(players) z where z->>'twitterId'=h or z->>'name'=nm) then raise exception '名前またはTwitter IDが重複しています'; end if;
   aid:=null; pw:=null;
   select id into aid from pokeca_private.accounts where role='player' and handle=h;
   if aid is null then
    pw:=encode(extensions.gen_random_bytes(16),'hex');
    insert into pokeca_private.accounts(role,handle,password_hash,display_name,password_setup_required,setup_expires_at) values('player',h,extensions.crypt(pw,extensions.gen_salt('bf',10)),nm,true,now()+interval '7 days') returning id into aid;
    creds:=jsonb_build_array(jsonb_build_object('name',nm,'twitterId',h,'password',pw));
   end if;
   if exists(select 1 from jsonb_array_elements(players) z where (z->>'accountId')::bigint=aid) then raise exception '登録済みの参加者です'; end if;
   if exists(select 1 from pokeca_private.scheduled_events ce where ce.tournament_id=e.id and not exists(select 1 from pokeca_private.event_responses er where er.schedule_id=ce.id and er.account_id=aid and er.status='yes' and er.terms_revision=ce.revision)) then raise exception 'イベントで参加資格等への同意が必要です'; end if;
   -- Append only. Player ids are positional; never renumber or rewrite old rounds.
   x:=n+1;
   select coalesce(max((z->>'seed')::int),0)+1 into y from jsonb_array_elements(players) z;
   s:=jsonb_set(jsonb_set(s,'{players}',players||jsonb_build_array(jsonb_build_object('id',x,'accountId',aid,'name',nm,'twitterId',h,'seed',y,'deck','','logged',false,'dropped',false,'joinRound',nr+1))),'{settings,count}',to_jsonb(x));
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
   if exists(select 1 from jsonb_array_elements(players) z where not (z->>'dropped')::boolean and coalesce((z->>'joinRound')::int,1)<=nr+1 and coalesce(trim(z->>'deck'),'')='') then raise exception '参加者全員の使用デッキを登録してから対戦表を生成してください'; end if;
   select array_agg((z->>'id')::int order by (z->>'id')::int) into active from jsonb_array_elements(players) z where not (z->>'dropped')::boolean and coalesce((z->>'joinRound')::int,1)<=nr+1;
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
   if p_data->>'mode'='start' and nr=1 and exists(select 1 from jsonb_array_elements(players) z where not (z->>'dropped')::boolean and coalesce((z->>'joinRound')::int,1)<=nr and coalesce(trim(z->>'deck'),'')='') then raise exception '未登録の使用デッキがあります'; end if;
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
 if admin then perform pokeca_private.log_action(a.id,p_action,e.id,case when p_action in ('add_player','remove_player') then aid when p_action in ('reissue','deck','drop') then (players->(x-1)->>'accountId')::bigint else null end,case when p_action in ('report','correct') then jsonb_build_object('round',j,'table',k,'result',res) when p_action in ('next','repair') then jsonb_build_object('round',nr+1) else '{}'::jsonb end); end if;
 return jsonb_build_object('ok',true,'revision',i,'credentials',creds);
end $$;

revoke all on function public.pokeca_api(text,text,jsonb) from public,pokeca_runtime;
grant execute on function public.pokeca_api(text,text,jsonb) to pokeca_runtime;
commit;
