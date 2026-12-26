-- Test branch only. Synthetic test data is rolled back by the enclosing subtransaction.
DO $$
DECLARE
 h text:='v34_'||substr(md5(clock_timestamp()::text),1,8); at text; p1 text; p2 text; p3 text; p4 text; ev bigint; rev int; g jsonb; c jsonb; people jsonb; denied boolean; before_accounts bigint; before_events bigint; x int; matches jsonb:='[{"a":1,"b":2},{"a":3,"b":4}]';
BEGIN
 PERFORM set_config('plpgsql.check_asserts','on',true);
 SELECT count(*) INTO before_accounts FROM pokeca_private.accounts;
 SELECT count(*) INTO before_events FROM pokeca_private.events;
 BEGIN
  IF EXISTS(SELECT 1 FROM pokeca_private.events WHERE NOT archived) THEN RAISE EXCEPTION 'Use an isolated test branch with no active event'; END IF;
  PERFORM pokeca_private.set_admin(h,'TestOnly_34Password');
  at:=public.pokeca_login('admin',h,'TestOnly_34Password')->>'token'; ASSERT at IS NOT NULL;
  people:=(SELECT jsonb_agg(jsonb_build_object('name','Test'||i,'twitterId',h||i) ORDER BY i) FROM generate_series(1,4) i);
  c:=public.pokeca_api(at,'create',jsonb_build_object('title','Casual test','mode','casual','count',4,'rounds',2,'minutes',1,'players',people)); ev:=(c->>'id')::bigint;
  p1:=public.pokeca_login('player',h||'1',c#>>'{credentials,0,password}')->>'token';
  p2:=public.pokeca_login('player',h||'2',c#>>'{credentials,1,password}')->>'token';
  p3:=public.pokeca_login('player',h||'3',c#>>'{credentials,2,password}')->>'token';
  p4:=public.pokeca_login('player',h||'4',c#>>'{credentials,3,password}')->>'token';
  ASSERT p1 IS NOT NULL AND p2 IS NOT NULL AND p3 IS NOT NULL AND p4 IS NOT NULL;
  g:=public.pokeca_api(p1,'deck_history','{}'); ASSERT g->'decks'='[]'::jsonb;
  g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev));
  denied:=false; BEGIN PERFORM public.pokeca_api(at,'next',jsonb_build_object('id',ev,'revision',g->'revision','force',true,'matches',matches)); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
  PERFORM public.pokeca_api(p1,'deck',jsonb_build_object('id',ev,'deck','OldDeck'));
  PERFORM public.pokeca_api(p2,'deck',jsonb_build_object('id',ev,'deck','OpponentOld'));
  PERFORM public.pokeca_api(p3,'deck',jsonb_build_object('id',ev,'deck','Unrelated3'));
  PERFORM public.pokeca_api(p4,'deck',jsonb_build_object('id',ev,'deck','Unrelated4'));
  g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); ASSERT g#>>'{state,settings,mode}'='casual';
  PERFORM public.pokeca_api(at,'next',jsonb_build_object('id',ev,'revision',g->'revision','force',true,'matches',matches));
  -- Simulate the legacy v3.4 forced start with a blank deck on this synthetic event.
  UPDATE pokeca_private.events SET state=jsonb_set(jsonb_set(state,'{players,0,deck}','""'::jsonb),'{rounds,0,matches,0,deckA}','""'::jsonb),revision=revision+1 WHERE id=ev;
  g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev));
  denied:=false; BEGIN PERFORM public.pokeca_api(at,'timer',jsonb_build_object('id',ev,'revision',g->'revision','mode','start')); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
  denied:=false; BEGIN PERFORM public.pokeca_api(p1,'report',jsonb_build_object('id',ev,'round',1,'table',1,'pairVersion',0,'result','a','sideA',6,'sideB',2)); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
  -- Other tables and admin corrections must not close the first-registration window.
  denied:=false; BEGIN PERFORM public.pokeca_api(p3,'report',jsonb_build_object('id',ev,'round',1,'table',2,'pairVersion',0,'result','a','sideA',6,'sideB',2)); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
  denied:=false; BEGIN PERFORM public.pokeca_api(at,'correct',jsonb_build_object('id',ev,'revision',g->'revision','round',1,'table',2,'pairVersion',0,'result','a','sideA',6,'sideB',2)); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
  PERFORM public.pokeca_api(p1,'deck',jsonb_build_object('id',ev,'round',1,'deck','OldDeck'));
  g:=public.pokeca_api(p1,'get',jsonb_build_object('id',ev)); rev:=(g->>'revision')::int;
  ASSERT g#>>'{state,rounds,0,matches,0,deckA}'='OldDeck'; ASSERT g#>'{state,rounds,0,matches,0,deckB}' IS NULL; ASSERT g#>'{state,rounds,0,matches,1,deckA}' IS NULL; ASSERT g#>'{state,rounds,0,matches,1,deckB}' IS NULL;
  g:=public.pokeca_api(p1,'get',jsonb_build_object('id',ev,'knownRevision',rev)); ASSERT (g->>'unchanged')::boolean AND NOT g?'state';
  denied:=false; BEGIN PERFORM public.pokeca_api(p1,'deck',jsonb_build_object('id',ev,'round',1,'deck','Forbidden')); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
  PERFORM public.pokeca_api(p1,'report',jsonb_build_object('id',ev,'round',1,'table',1,'pairVersion',0,'result','a','sideA',6,'sideB',2,'first','a'));
  denied:=false; BEGIN PERFORM public.pokeca_api(p1,'deck',jsonb_build_object('id',ev,'round',1,'deck','TooEarly')); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
  PERFORM public.pokeca_api(p3,'report',jsonb_build_object('id',ev,'round',1,'table',2,'pairVersion',0,'result','a','sideA',6,'sideB',2,'first','a'));
  PERFORM public.pokeca_api(p1,'deck',jsonb_build_object('id',ev,'round',1,'deck','NewDeck'));
  PERFORM public.pokeca_api(p2,'deck',jsonb_build_object('id',ev,'round',1,'deck','OpponentNew'));
  g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); ASSERT g#>>'{state,rounds,0,matches,0,deckA}'='OldDeck'; ASSERT g#>>'{state,players,0,deck}'='NewDeck';
  PERFORM public.pokeca_api(at,'next',jsonb_build_object('id',ev,'revision',g->'revision','matches','[{"a":1,"b":3},{"a":2,"b":4}]'::jsonb));
  g:=public.pokeca_api(p1,'get',jsonb_build_object('id',ev,'knownRevision',rev)); ASSERT g?'state'; ASSERT g#>>'{state,rounds,1,matches,0,deckA}'='NewDeck'; ASSERT g#>'{state,rounds,1,matches,0,deckB}' IS NULL;
  denied:=false; BEGIN PERFORM public.pokeca_api(p1,'deck',jsonb_build_object('id',ev,'round',1,'deck','Stale')); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
  PERFORM public.pokeca_api(p1,'report',jsonb_build_object('id',ev,'round',2,'table',1,'pairVersion',0,'result','b','sideA',2,'sideB',6,'first','b'));
  PERFORM public.pokeca_api(p2,'report',jsonb_build_object('id',ev,'round',2,'table',2,'pairVersion',0,'result','a','sideA',6,'sideB',2));
  g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); PERFORM public.pokeca_api(at,'finish',jsonb_build_object('id',ev,'revision',g->'revision'));
  g:=public.pokeca_api(p1,'get',jsonb_build_object('id',ev)); ASSERT g#>>'{state,rounds,0,matches,0,deckB}'='OpponentOld'; ASSERT g#>'{state,players,1,deck}' IS NULL; ASSERT g#>'{state,rounds,1,matches,1,deckA}' IS NULL; ASSERT position('OpponentNew' in g::text)=0;
  g:=public.pokeca_api(p1,'analysis','{}'); ASSERT jsonb_array_length(g->'matches')=2; ASSERT EXISTS(SELECT 1 FROM jsonb_array_elements(g->'matches') m WHERE m->>'deck'='OldDeck' AND m->>'result'='win' AND (m->>'first')::boolean); ASSERT EXISTS(SELECT 1 FROM jsonb_array_elements(g->'matches') m WHERE m->>'deck'='NewDeck' AND m->>'result'='lose' AND NOT (m->>'first')::boolean);
  g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); PERFORM public.pokeca_api(at,'archive',jsonb_build_object('id',ev,'revision',g->'revision'));
  g:=public.pokeca_api(p1,'deck_history','{}'); ASSERT jsonb_array_length(g->'decks')=2; ASSERT (g->'decks')?'OldDeck' AND (g->'decks')?'NewDeck'; ASSERT NOT (g->'decks')?'OpponentNew';
  g:=public.pokeca_api(p2,'deck_history','{}'); ASSERT (g->'decks')?'OpponentOld' AND NOT (g->'decks')?'OldDeck';
  denied:=false; BEGIN PERFORM public.pokeca_api(at,'deck_history','{}'); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
  -- Legacy swiss creation omits mode, and players cannot change deck after the start.
  c:=public.pokeca_api(at,'create',jsonb_build_object('title','Swiss test','count',4,'rounds',2,'minutes',1,'players',people)); ev:=(c->>'id')::bigint; ASSERT jsonb_array_length(c->'credentials')=0;
  PERFORM public.pokeca_api(p1,'deck',jsonb_build_object('id',ev,'deck','OldDeck'));
  PERFORM public.pokeca_api(p2,'deck',jsonb_build_object('id',ev,'deck','OpponentOld'));
  PERFORM public.pokeca_api(p3,'deck',jsonb_build_object('id',ev,'deck','Unrelated3'));
  PERFORM public.pokeca_api(p4,'deck',jsonb_build_object('id',ev,'deck','Unrelated4'));
  g:=public.pokeca_api(at,'get',jsonb_build_object('id',ev)); ASSERT g#>>'{state,settings,mode}'='swiss';
  PERFORM public.pokeca_api(at,'next',jsonb_build_object('id',ev,'revision',g->'revision','force',true,'matches',matches));
  denied:=false; BEGIN PERFORM public.pokeca_api(p1,'deck',jsonb_build_object('id',ev,'round',1,'deck','NoChange')); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
  RAISE EXCEPTION USING ERRCODE='ZX341',MESSAGE='rollback synthetic test data';
 EXCEPTION WHEN SQLSTATE 'ZX341' THEN NULL;
 END;
 ASSERT (SELECT count(*) FROM pokeca_private.accounts)=before_accounts;
 ASSERT (SELECT count(*) FROM pokeca_private.events)=before_events;
 RAISE NOTICE 'PASS V3.4.1: mandatory decks, own deck history, safe late registration, snapshots, deck-change restrictions, privacy, revision, analysis, account reuse, swiss compatibility';
END $$;
