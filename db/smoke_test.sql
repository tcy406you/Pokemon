-- Run AFTER setup.sql, on a dedicated test/new project with no active event.
-- Rollback: no sample accounts/event remain. Never run on a live tournament.
begin;
do $$
declare at text; p1 text; p2 text; p3 text; p4 text; c jsonb; g jsonb; ev bigint; denied boolean; rev int; h text:='smoke_'||substr(md5(clock_timestamp()::text),1,6);
begin
 if exists(select 1 from pokeca_private.events where not archived) then raise exception '進行中の大会があるためテスト中止'; end if;
 if has_schema_privilege('pokeca_runtime','public','CREATE') or has_schema_privilege('pokeca_runtime','pokeca_private','USAGE') or has_table_privilege('pokeca_runtime','pokeca_private.events','SELECT') or has_table_privilege('pokeca_runtime','pokeca_private.accounts','SELECT') then raise exception '直接参照権限が残っています'; end if;
 if not has_function_privilege('pokeca_runtime','public.pokeca_login(text,text,text)','EXECUTE') or not has_function_privilege('pokeca_runtime','public.pokeca_api(text,text,jsonb)','EXECUTE') or has_function_privilege('pokeca_runtime','pokeca_private.set_admin(text,text)','EXECUTE') then raise exception 'RPC権限が不正です'; end if;
 perform pokeca_private.set_admin(h,'TestOnly_1Password');
 at:=public.pokeca_login('admin',h,'TestOnly_1Password')->>'token'; assert at is not null;
 c:=public.pokeca_api(at,'create',jsonb_build_object('title','SQL smoke','count',4,'rounds',2,'minutes',25,'players',jsonb_build_array(jsonb_build_object('name','A','twitterId',h||'a'),jsonb_build_object('name','B','twitterId',h||'b'),jsonb_build_object('name','C','twitterId',h||'c'),jsonb_build_object('name','D','twitterId',h||'d'))));
 ev:=(c->>'id')::bigint;
 p1:=public.pokeca_login('player',h||'a',c#>>'{credentials,0,password}')->>'token';
 p2:=public.pokeca_login('player',h||'b',c#>>'{credentials,1,password}')->>'token';
 p3:=public.pokeca_login('player',h||'c',c#>>'{credentials,2,password}')->>'token';
 p4:=public.pokeca_login('player',h||'d',c#>>'{credentials,3,password}')->>'token';
 assert p1 is not null and p2 is not null and p3 is not null and p4 is not null;
 assert public.pokeca_login('player',h||'a','incorrect')->>'error' is not null;
 perform public.pokeca_api(p1,'get',jsonb_build_object('id',ev)); perform public.pokeca_api(p2,'get',jsonb_build_object('id',ev)); perform public.pokeca_api(p3,'get',jsonb_build_object('id',ev)); perform public.pokeca_api(p4,'get',jsonb_build_object('id',ev));
 perform public.pokeca_api(p1,'deck',jsonb_build_object('id',ev,'deck','DeckA'));
 perform public.pokeca_api(p2,'deck',jsonb_build_object('id',ev,'deck','DeckB'));
 perform public.pokeca_api(p3,'deck',jsonb_build_object('id',ev,'deck','DeckC'));
 perform public.pokeca_api(p4,'deck',jsonb_build_object('id',ev,'deck','DeckD'));
 g:=public.pokeca_api(p1,'get',jsonb_build_object('id',ev)); assert g#>>'{state,players,0,deck}'='DeckA'; assert not ((g#>'{state,players,1}')?'deck'); assert not ((g#>'{state,players,0}')?'accountId');
 g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); assert g#>>'{state,players,1,deck}'='DeckB'; rev:=(g->>'revision')::int;
 denied:=false; begin perform public.pokeca_api(p1,'next',jsonb_build_object('id',ev,'revision',rev,'matches','[{"a":1,"b":2},{"a":3,"b":4}]'::jsonb)); exception when others then denied:=true; end; assert denied;
 perform public.pokeca_api(at,'next',jsonb_build_object('id',ev,'revision',rev,'matches','[{"a":1,"b":2},{"a":3,"b":4}]'::jsonb));
 g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); rev:=(g->>'revision')::int;
 denied:=false; begin perform public.pokeca_api(at,'next',jsonb_build_object('id',ev,'revision',rev,'matches','[{"a":1,"b":3},{"a":2,"b":4}]'::jsonb)); exception when others then denied:=true; end; assert denied;
 denied:=false; begin perform public.pokeca_api(p1,'deck',jsonb_build_object('id',ev,'deck','Changed')); exception when others then denied:=true; end; assert denied;
 denied:=false; begin perform public.pokeca_api(p1,'report',jsonb_build_object('id',ev,'round',1,'table',2,'result','a','sideA',6,'sideB',3)); exception when others then denied:=true; end; assert denied;
 perform public.pokeca_api(p1,'report',jsonb_build_object('id',ev,'round',1,'table',1,'result','a','sideA',6,'sideB',3));
 denied:=false; begin perform public.pokeca_api(p2,'report',jsonb_build_object('id',ev,'round',1,'table',1,'result','b','sideA',3,'sideB',6)); exception when others then denied:=true; end; assert denied;
 perform public.pokeca_api(p3,'report',jsonb_build_object('id',ev,'round',1,'table',2,'result','draw','sideA',0,'sideB',0));
 g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); rev:=(g->>'revision')::int;
 perform public.pokeca_api(at,'next',jsonb_build_object('id',ev,'revision',rev,'matches','[{"a":1,"b":3},{"a":2,"b":4}]'::jsonb));
 perform public.pokeca_api(p1,'report',jsonb_build_object('id',ev,'round',2,'table',1,'result','b','sideA',2,'sideB',6));
 perform public.pokeca_api(p2,'report',jsonb_build_object('id',ev,'round',2,'table',2,'result','a','sideA',6,'sideB',1));
 g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); rev:=(g->>'revision')::int;
 perform public.pokeca_api(at,'finish',jsonb_build_object('id',ev,'revision',rev));
 g:=public.pokeca_api(p1,'get',jsonb_build_object('id',ev)); assert g#>>'{state,players,1,deck}'='DeckB'; assert g#>>'{state,players,2,deck}'='DeckC'; assert not ((g#>'{state,players,3}')?'deck'); rev:=(g->>'revision')::int;
 perform public.pokeca_api(at,'archive',jsonb_build_object('id',ev,'revision',rev));
 g:=public.pokeca_api(p1,'get',jsonb_build_object('id',ev)); assert (g->>'archived')::boolean;
 denied:=false; begin perform public.pokeca_api(p1,'report',jsonb_build_object('id',ev,'round',2,'table',1,'result','a','sideA',6,'sideB',0)); exception when others then denied:=true; end; assert denied;
 raise notice 'PASS: authentication, permissions, deck privacy, duplicate report, next round gate, archive';
end $$;
rollback;
