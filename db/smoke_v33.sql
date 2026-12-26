-- Run as DB owner on a test branch, with no unarchived event. All test rows rolled back.
-- Identity sequences may advance; do not run this against a live tournament.
begin;
do $$
declare h text:='v33_'||substr(md5(clock_timestamp()::text),1,7); at text; p1 text; p2 text; oldpw text; aid bigint; ev bigint; ev2 bigint; ev3 bigint; rev int; c jsonb; g jsonb; people jsonb; denied boolean; before_accounts bigint; before_events bigint;
begin
 perform set_config('plpgsql.check_asserts','on',true);
 if exists(select 1 from pokeca_private.events where not archived) then raise exception '大会を保存して初期化してからテストしてください'; end if;
 select count(*) into before_accounts from pokeca_private.accounts;
 select count(*) into before_events from pokeca_private.events;
 perform pokeca_private.set_admin(h,'TestOnly_1Password');
 at:=public.pokeca_login('admin',h,'TestOnly_1Password')->>'token'; assert at is not null;
 people:=jsonb_build_array(jsonb_build_object('name','A','twitterId',h||'a'),jsonb_build_object('name','B','twitterId',h||'b'));
 c:=public.pokeca_api(at,'create',jsonb_build_object('title','Normal test','count',2,'rounds',1,'minutes',1,'players',people)); ev:=(c->>'id')::bigint; oldpw:=c#>>'{credentials,0,password}';
 assert jsonb_array_length(c->'credentials')=2;
 p1:=public.pokeca_login('player',h||'a',oldpw)->>'token'; p2:=public.pokeca_login('player',h||'b',c#>>'{credentials,1,password}')->>'token'; assert p1 is not null and p2 is not null;
 select id into aid from pokeca_private.accounts where role='player' and handle=h||'a';
 -- Admin cannot delete a user registered to a live tournament.
 denied:=false; begin perform public.pokeca_api(at,'user_delete',jsonb_build_object('accountId',aid,'confirm',h||'a')); exception when sqlstate 'P0001' then denied:=true; end; assert denied;
 g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); rev:=(g->>'revision')::int;
 -- Player cannot end or delete tournaments, nor delete an account.
 denied:=false; begin perform public.pokeca_api(p1,'force_end',jsonb_build_object('id',ev,'revision',rev,'confirm','Normal test')); exception when sqlstate 'P0001' then denied:=true; end; assert denied;
 denied:=false; begin perform public.pokeca_api(p1,'user_delete',jsonb_build_object('accountId',aid,'confirm',h||'a')); exception when sqlstate 'P0001' then denied:=true; end; assert denied;
 denied:=false; begin perform public.pokeca_api(at,'event_delete',jsonb_build_object('id',ev,'revision',rev,'confirm','Normal test')); exception when sqlstate 'P0001' then denied:=true; end; assert denied;
 perform public.pokeca_api(p1,'deck',jsonb_build_object('id',ev,'deck','同名デッキ')); perform public.pokeca_api(p2,'deck',jsonb_build_object('id',ev,'deck','同名デッキ'));
 g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev));
 perform public.pokeca_api(at,'next',jsonb_build_object('id',ev,'revision',g->'revision','force',true,'matches','[{"a":1,"b":2}]'::jsonb));
 perform public.pokeca_api(p1,'report',jsonb_build_object('id',ev,'round',1,'table',1,'pairVersion',0,'result','a','sideA',6,'sideB',2,'first','a'));
 g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); perform public.pokeca_api(at,'finish',jsonb_build_object('id',ev,'revision',g->'revision'));
 g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); perform public.pokeca_api(at,'archive',jsonb_build_object('id',ev,'revision',g->'revision'));
 -- Reuse accounts and old credentials, then force-end a partly played tournament.
 c:=public.pokeca_api(at,'create',jsonb_build_object('title','Cancelled test','count',2,'rounds',2,'minutes',1,'players',people)); ev2:=(c->>'id')::bigint; assert jsonb_array_length(c->'credentials')=0;
 assert public.pokeca_login('player',h||'a',oldpw)->>'token' is not null;
 g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev2)); perform public.pokeca_api(at,'next',jsonb_build_object('id',ev2,'revision',g->'revision','force',true,'matches','[{"a":1,"b":2}]'::jsonb));
 g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev2)); perform public.pokeca_api(at,'timer',jsonb_build_object('id',ev2,'revision',g->'revision','mode','start'));
 perform public.pokeca_api(p1,'report',jsonb_build_object('id',ev2,'round',1,'table',1,'pairVersion',0,'result','a','sideA',6,'sideB',2));
 g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev2)); rev:=(g->>'revision')::int;
 denied:=false; begin perform public.pokeca_api(at,'force_end',jsonb_build_object('id',ev2,'revision',rev-1,'confirm','Cancelled test')); exception when sqlstate 'P0001' then denied:=true; end; assert denied;
 denied:=false; begin perform public.pokeca_api(at,'force_end',jsonb_build_object('id',ev2,'revision',rev,'confirm','wrong')); exception when sqlstate 'P0001' then denied:=true; end; assert denied;
 perform public.pokeca_api(at,'force_end',jsonb_build_object('id',ev2,'revision',rev,'confirm','Cancelled test'));
 g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev2)); assert (g->>'archived')::boolean and g#>>'{state,phase}'='cancelled' and g#>>'{state,timer}' is null; assert g#>>'{state,rounds,0,matches,0,result}'='a';
 g:=public.pokeca_api(p1,'analysis','{}'); assert jsonb_array_length(g->'entries')=1 and jsonb_array_length(g->'matches')=1 and g#>>'{matches,0,eventId}'=ev::text;
 denied:=false; begin perform public.pokeca_api(p1,'report',jsonb_build_object('id',ev2,'round',1,'table',1,'result','a','sideA',6,'sideB',0)); exception when sqlstate 'P0001' then denied:=true; end; assert denied;
 -- Deleting a user retains old snapshots and revokes all sessions.
 denied:=false; begin perform public.pokeca_api(at,'user_delete',jsonb_build_object('accountId',aid,'confirm','wrong')); exception when sqlstate 'P0001' then denied:=true; end; assert denied;
 perform public.pokeca_api(at,'user_delete',jsonb_build_object('accountId',aid,'confirm',h||'a'));
 assert not exists(select 1 from pokeca_private.accounts where id=aid); assert not exists(select 1 from pokeca_private.sessions where account_id=aid);
 assert public.pokeca_login('player',h||'a',oldpw)->>'error' is not null;
 denied:=false; begin perform public.pokeca_api(p1,'list','{}'); exception when sqlstate 'P0001' then denied:=true; end; assert denied;
 g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); assert g#>>'{state,players,0,name}'='A' and g#>>'{state,rounds,0,matches,0,result}'='a';
 -- Deleted ID can be registered anew; new identity does not inherit old results.
 c:=public.pokeca_api(at,'create',jsonb_build_object('title','New test','count',2,'rounds',1,'minutes',1,'players',people)); ev3:=(c->>'id')::bigint; assert jsonb_array_length(c->'credentials')=1; assert c#>>'{credentials,0,twitterId}'=h||'a';
 p1:=public.pokeca_login('player',h||'a',c#>>'{credentials,0,password}')->>'token'; assert p1 is not null;
 denied:=false; begin perform public.pokeca_api(p1,'get',jsonb_build_object('id',ev)); exception when sqlstate 'P0001' then denied:=true; end; assert denied;
 g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev3)); perform public.pokeca_api(at,'cancel_ready',jsonb_build_object('id',ev3,'revision',g->'revision'));
 -- Removing one finished event removes only its history, not accounts or other events.
 g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); rev:=(g->>'revision')::int;
 denied:=false; begin perform public.pokeca_api(p2,'event_delete',jsonb_build_object('id',ev,'revision',rev,'confirm','Normal test')); exception when sqlstate 'P0001' then denied:=true; end; assert denied;
 perform public.pokeca_api(at,'event_delete',jsonb_build_object('id',ev,'revision',rev,'confirm','Normal test'));
 assert not exists(select 1 from pokeca_private.events where id=ev); assert exists(select 1 from pokeca_private.events where id=ev2); assert (select count(*) from pokeca_private.accounts)=before_accounts+3;
 g:=public.pokeca_api(p2,'analysis','{}'); assert jsonb_array_length(g->'matches')=0;
 g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev2)); perform public.pokeca_api(at,'event_delete',jsonb_build_object('id',ev2,'revision',g->'revision','confirm','Cancelled test'));
 assert (select count(*) from pokeca_private.events)=before_events;
 raise notice 'PASS V3.3: confirmation/revision/permissions, user deletion + retained history, cancellation exclusion, event deletion, account reuse';
end $$;
rollback;
