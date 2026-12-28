-- Isolated CI only. Use the existing ready v39 fixture.
DO $$
DECLARE f public.v39_fixture%rowtype; g jsonb; old jsonb; d jsonb; rev int; denied boolean; val jsonb; k int;
BEGIN
 SELECT * INTO f FROM public.v39_fixture;
 g:=public.pokeca_api(f.admin_token,'get',jsonb_build_object('id',f.tournament_id)); old:=g->'state'; rev:=(g->>'revision')::int;
 d:=jsonb_build_object('id',f.tournament_id,'revision',rev,'rounds',3,'minutes',20);
 denied:=false; BEGIN PERFORM public.pokeca_api(f.player_token,'update_settings',d); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
 -- Login can update revision. Read current revision after authorization check.
 g:=public.pokeca_api(f.admin_token,'get',jsonb_build_object('id',f.tournament_id)); rev:=(g->>'revision')::int; d:=d||jsonb_build_object('revision',rev); old:=g->'state';
 FOR val IN SELECT value FROM jsonb_array_elements('[0,31,1.5,"3",null]'::jsonb) LOOP
  denied:=false; BEGIN PERFORM public.pokeca_api(f.admin_token,'update_settings',d||jsonb_build_object('rounds',val)); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
 END LOOP;
 FOR val IN SELECT value FROM jsonb_array_elements('[0,181,1.5,"20",null]'::jsonb) LOOP
  denied:=false; BEGIN PERFORM public.pokeca_api(f.admin_token,'update_settings',d||jsonb_build_object('minutes',val)); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
 END LOOP;
 PERFORM public.pokeca_api(f.admin_token,'update_settings',d);
 g:=public.pokeca_api(f.admin_token,'get',jsonb_build_object('id',f.tournament_id)); ASSERT g#>>'{state,settings,rounds}'='3' AND g#>>'{state,settings,minutes}'='20'; ASSERT g#>'{state,players}'=old->'players';
 denied:=false; BEGIN PERFORM public.pokeca_api(f.admin_token,'update_settings',d); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
 rev:=(g->>'revision')::int;
 FOR k IN 1..2 LOOP
  g:=public.pokeca_api(f.admin_token,'deck',jsonb_build_object('id',f.tournament_id,'revision',rev,'player',k,'deck','Deck '||k,'round',0)); rev:=(g->>'revision')::int;
 END LOOP;
 g:=public.pokeca_api(f.admin_token,'next',jsonb_build_object('id',f.tournament_id,'revision',rev,'force',true,'matches','[{"a":1,"b":2}]'::jsonb));rev:=(g->>'revision')::int;
 g:=public.pokeca_api(f.admin_token,'get',jsonb_build_object('id',f.tournament_id));ASSERT g#>>'{state,timer,remaining}'='1200000';
 denied:=false; BEGIN PERFORM public.pokeca_api(f.admin_token,'update_settings',d||jsonb_build_object('revision',rev)); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
 denied:=false; BEGIN PERFORM public.pokeca_api(f.admin_token,'finish',jsonb_build_object('id',f.tournament_id,'revision',rev)); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
 g:=public.pokeca_api(f.admin_token,'report',jsonb_build_object('id',f.tournament_id,'revision',rev,'round',1,'table',1,'pairVersion',0,'result','a','sideA',6,'sideB',3));rev:=(g->>'revision')::int;
 g:=public.pokeca_api(f.admin_token,'next',jsonb_build_object('id',f.tournament_id,'revision',rev,'matches','[{"a":1,"b":2}]'::jsonb));rev:=(g->>'revision')::int;
 g:=public.pokeca_api(f.admin_token,'get',jsonb_build_object('id',f.tournament_id));old:=g#>'{state,rounds}';
 denied:=false; BEGIN PERFORM public.pokeca_api(f.player_token,'finish',jsonb_build_object('id',f.tournament_id,'revision',rev,'partial',true)); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
 PERFORM public.pokeca_api(f.admin_token,'finish',jsonb_build_object('id',f.tournament_id,'revision',rev,'partial',true));
 g:=public.pokeca_api(f.admin_token,'get',jsonb_build_object('id',f.tournament_id)); ASSERT g#>>'{state,phase}'='finished' AND g#>'{state,timer}'='null'::jsonb AND g#>>'{state,endedEarly}'='true'; ASSERT g#>'{state,rounds}'=old;
 ASSERT g#>>'{state,rounds,0,matches,0,result}'='a' AND g#>'{state,rounds,1,matches,0,result}'='null'::jsonb;
 RAISE NOTICE 'PASS V1.0.0 settings, permissions, timer, stale revision, partial finish and preserved results';
END $$;
