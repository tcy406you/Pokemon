-- Disposable PostgreSQL only; all synthetic test rows rolled back.
DO $$
DECLARE
 h text:='v37_'||substr(md5(clock_timestamp()::text),1,7); at text; p1 text; p2 text; p3 text; p4 text; ev bigint; g jsonb; c jsonb; old_round jsonb; old_hash text; account3 bigint; denied boolean; mode text; before_events bigint; before_accounts bigint; before_decks bigint;
BEGIN
 PERFORM set_config('plpgsql.check_asserts','on',true);
 SELECT count(*) INTO before_events FROM pokeca_private.events;
 SELECT count(*) INTO before_accounts FROM pokeca_private.accounts;
 SELECT count(*) INTO before_decks FROM pokeca_private.my_decks;
 BEGIN
  IF EXISTS(SELECT 1 FROM pokeca_private.events WHERE NOT archived) THEN RAISE EXCEPTION 'Use isolated test database'; END IF;
  PERFORM pokeca_private.set_admin(h,'AdminTest123456');
  at:=public.pokeca_login('admin',h,'AdminTest123456')->>'token'; ASSERT at IS NOT NULL;
  INSERT INTO pokeca_private.accounts(role,handle,password_hash,display_name) VALUES('player',h||'3',extensions.crypt('ExistingPassword123',extensions.gen_salt('bf',10)),'Existing') RETURNING id,password_hash INTO account3,old_hash;
  FOREACH mode IN ARRAY ARRAY['swiss','casual'] LOOP
   c:=public.pokeca_api(at,'create',jsonb_build_object('title','Late join test','mode',mode,'count',2,'rounds',2,'minutes',1,'players',jsonb_build_array(jsonb_build_object('name','A','twitterId',h||'1'),jsonb_build_object('name','B','twitterId',h||'2')))); ev:=(c->>'id')::bigint;
   IF mode='swiss' THEN
    p1:=public.pokeca_set_password(h||'1',c#>>'{credentials,0,password}','Player1TestPassword2026')->>'token';
    p2:=public.pokeca_set_password(h||'2',c#>>'{credentials,1,password}','Player2TestPassword2026')->>'token';
   ELSE
    ASSERT jsonb_array_length(c->'credentials')=0;
   END IF;
   ASSERT p1 IS NOT NULL AND p2 IS NOT NULL;
   PERFORM public.pokeca_api(p1,'deck',jsonb_build_object('id',ev,'deck','Deck A'));
   PERFORM public.pokeca_api(p2,'deck',jsonb_build_object('id',ev,'deck','Deck B'));
   g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev));
   PERFORM public.pokeca_api(at,'next',jsonb_build_object('id',ev,'revision',g->'revision','force',true,'matches','[{"a":1,"b":2}]'::jsonb));
   g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); old_round:=g#>'{state,rounds,0}';
   denied:=false; BEGIN PERFORM public.pokeca_api(p1,'add_player',jsonb_build_object('id',ev,'revision',g->'revision','name','Intruder','twitterId',h||'9')); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
   denied:=false; BEGIN PERFORM public.pokeca_api(at,'add_player',jsonb_build_object('id',ev,'revision',(g->>'revision')::int-1,'name','Stale','twitterId',h||'9')); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
   c:=public.pokeca_api(at,'add_player',jsonb_build_object('id',ev,'revision',g->'revision','name','Existing','twitterId','@'||upper(h||'3')));
   ASSERT c->'credentials'='[]'::jsonb;
   ASSERT (SELECT password_hash FROM pokeca_private.accounts WHERE id=account3)=old_hash;
   g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); ASSERT g#>'{state,rounds,0}'=old_round;
   ASSERT g#>>'{state,players,2,id}'='3' AND g#>>'{state,players,2,joinRound}'='2' AND g#>>'{state,settings,count}'='3';
   denied:=false; BEGIN PERFORM public.pokeca_api(at,'add_player',jsonb_build_object('id',ev,'revision',g->'revision','name','Duplicate','twitterId',h||'3')); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
   denied:=false; BEGIN PERFORM public.pokeca_api(at,'repair',jsonb_build_object('id',ev,'revision',g->'revision','matches','[{"a":1,"b":3},{"a":2,"b":null}]'::jsonb)); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
   PERFORM public.pokeca_api(at,'repair',jsonb_build_object('id',ev,'revision',g->'revision','matches','[{"a":1,"b":2}]'::jsonb));
   g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); PERFORM public.pokeca_api(at,'timer',jsonb_build_object('id',ev,'revision',g->'revision','mode','start'));
   g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); old_round:=g#>'{state,rounds,0}';
   c:=public.pokeca_api(at,'add_player',jsonb_build_object('id',ev,'revision',g->'revision','name','New','twitterId',h||'4'));
   IF mode='swiss' THEN
    ASSERT (c#>>'{credentials,0,password}') ~ '^[a-f0-9]{32}$';
    p4:=public.pokeca_set_password(h||'4',c#>>'{credentials,0,password}','Player4TestPassword2026')->>'token'; ASSERT p4 IS NOT NULL;
   ELSE
    ASSERT c->'credentials'='[]'::jsonb;
   END IF;
   p3:=public.pokeca_login('player',h||'3','ExistingPassword123')->>'token'; ASSERT p3 IS NOT NULL;
   g:=public.pokeca_api(p3,'get',jsonb_build_object('id',ev)); ASSERT g#>>'{state,players,2,joinRound}'='2'; ASSERT g#>'{state,players,0,deck}' IS NULL;
   PERFORM public.pokeca_api(p3,'deck',jsonb_build_object('id',ev,'round',1,'deck','Late Deck','deckCode','AbCd12-EfGh34-IjKl56'));
   denied:=false; BEGIN PERFORM public.pokeca_api(p3,'report',jsonb_build_object('id',ev,'round',1,'table',1,'pairVersion',1,'result','a','sideA',6,'sideB',0)); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
   g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); ASSERT g#>'{state,rounds,0}'=old_round;
   PERFORM public.pokeca_api(p1,'report',jsonb_build_object('id',ev,'round',1,'table',1,'pairVersion',1,'result','a','sideA',6,'sideB',2));
   g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev));old_round:=g#>'{state,rounds,0}';
   denied:=false; BEGIN PERFORM public.pokeca_api(at,'next',jsonb_build_object('id',ev,'revision',g->'revision','matches','[{"a":1,"b":3},{"a":2,"b":4}]'::jsonb)); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
   PERFORM public.pokeca_api(p4,'deck',jsonb_build_object('id',ev,'round',1,'deck','New Deck'));
   g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev));
   PERFORM public.pokeca_api(at,'next',jsonb_build_object('id',ev,'revision',g->'revision','matches','[{"a":1,"b":3},{"a":2,"b":4}]'::jsonb));
   g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); ASSERT g#>'{state,rounds,0}'=old_round AND g#>>'{state,rounds,1,matches,0,codeB}'='AbCd12-EfGh34-IjKl56';
   denied:=false; BEGIN PERFORM public.pokeca_api(at,'add_player',jsonb_build_object('id',ev,'revision',g->'revision','name','Too Late','twitterId',h||'9')); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
   denied:=false; BEGIN PERFORM public.pokeca_api(p3,'deck',jsonb_build_object('id',ev,'round',2,'deck','Forbidden')); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
   PERFORM public.pokeca_api(p3,'report',jsonb_build_object('id',ev,'round',2,'table',1,'pairVersion',0,'result','b','sideA',2,'sideB',6));
   PERFORM public.pokeca_api(p4,'report',jsonb_build_object('id',ev,'round',2,'table',2,'pairVersion',0,'result','b','sideA',2,'sideB',6));
   g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); PERFORM public.pokeca_api(at,'finish',jsonb_build_object('id',ev,'revision',g->'revision'));
   g:=public.pokeca_api(p3,'analysis','{}'); ASSERT jsonb_array_length(g->'matches')=case when mode='swiss' then 1 else 2 end; ASSERT NOT EXISTS(SELECT 1 FROM jsonb_array_elements(g->'matches') mm WHERE mm->>'result'<>'win');
   g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); PERFORM public.pokeca_api(at,'archive',jsonb_build_object('id',ev,'revision',g->'revision'));
  END LOOP;
  RAISE EXCEPTION USING ERRCODE='ZX370',MESSAGE='rollback synthetic data';
 EXCEPTION WHEN SQLSTATE 'ZX370' THEN NULL;
 END;
 ASSERT (SELECT count(*) FROM pokeca_private.events)=before_events;
 ASSERT (SELECT count(*) FROM pokeca_private.accounts)=before_accounts;
 ASSERT (SELECT count(*) FROM pokeca_private.my_decks)=before_decks;
 RAISE NOTICE 'PASS V3.7: Swiss and casual late entry, account reuse and new setup, current round unchanged, repair and timer, deck gating, stats, final round restriction';
END $$;
