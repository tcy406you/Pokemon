-- Disposable CI database only: verify preservation and the ready-stage addition path.
DO $$
DECLARE f public.v37_ready_fixture%rowtype; g jsonb; c jsonb; n int; denied boolean;
BEGIN
 SELECT * INTO f FROM public.v37_ready_fixture;
 ASSERT (SELECT state=f.original_state AND revision=f.original_revision FROM pokeca_private.events WHERE id=f.event_id);
 g:=public.pokeca_api(f.token,'get',jsonb_build_object('id',f.event_id));
 c:=public.pokeca_api(f.token,'add_player',jsonb_build_object('id',f.event_id,'revision',g->'revision','name','Ready C','twitterId','v37readyc'));
 ASSERT (c#>>'{credentials,0,password}') ~ '^[a-f0-9]{32}$';
 g:=public.pokeca_api(f.token,'get',jsonb_build_object('id',f.event_id));
 ASSERT g#>>'{state,players,2,joinRound}'='1' AND g#>>'{state,settings,count}'='3';
 ASSERT g#>'{state,rounds}'='[]'::jsonb;
 -- Fill the event to its actual 32-player cap using distinct synthetic users.
 FOR n IN 4..32 LOOP
  c:=public.pokeca_api(f.token,'add_player',jsonb_build_object('id',f.event_id,'revision',g->'revision','name','Ready '||n,'twitterId','v37ready'||n));
  g:=public.pokeca_api(f.token,'get',jsonb_build_object('id',f.event_id));
 END LOOP;
 ASSERT g#>>'{state,settings,count}'='32';
 denied:=false; BEGIN PERFORM public.pokeca_api(f.token,'add_player',jsonb_build_object('id',f.event_id,'revision',g->'revision','name','Over limit','twitterId','v37overflow')); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
 PERFORM public.pokeca_api(f.token,'cancel_ready',jsonb_build_object('id',f.event_id,'revision',g->'revision'));
 RAISE NOTICE 'PASS V3.7: ready event migration preserved state/revision, pre-start add, cap 32';
END $$;
