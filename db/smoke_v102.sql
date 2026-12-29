-- Isolated CI only; exercises both pairing modes with zero registered decks.
DO $$
DECLARE f public.v39_fixture%rowtype; g jsonb; rev int; ev bigint; mode_name text; old_round jsonb;
BEGIN
 SELECT * INTO f FROM public.v39_fixture;
 g:=public.pokeca_api(f.admin_token,'get',jsonb_build_object('id',f.tournament_id));
 PERFORM public.pokeca_api(f.admin_token,'archive',jsonb_build_object('id',f.tournament_id,'revision',(g->>'revision')::int));
 FOREACH mode_name IN ARRAY ARRAY['swiss','casual'] LOOP
  g:=public.pokeca_api(f.admin_token,'create',jsonb_build_object('title','Optional decks '||mode_name,'mode',mode_name,'count',2,'rounds',2,'minutes',25,'players','[{"name":"Optional A","twitterId":"optional_a"},{"name":"Optional B","twitterId":"optional_b"}]'::jsonb));
  ev:=(g->>'id')::bigint;
  g:=public.pokeca_api(f.admin_token,'get',jsonb_build_object('id',ev));rev:=(g->>'revision')::int;
  ASSERT g#>>'{state,players,0,deck}'='' AND g#>>'{state,players,1,deck}'='';
  g:=public.pokeca_api(f.admin_token,'next',jsonb_build_object('id',ev,'revision',rev,'force',true,'matches','[{"a":1,"b":2}]'::jsonb));rev:=(g->>'revision')::int;
  g:=public.pokeca_api(f.admin_token,'repair',jsonb_build_object('id',ev,'revision',rev,'matches','[{"a":2,"b":1}]'::jsonb));rev:=(g->>'revision')::int;
  g:=public.pokeca_api(f.admin_token,'timer',jsonb_build_object('id',ev,'revision',rev,'mode','start'));rev:=(g->>'revision')::int;
  g:=public.pokeca_api(f.admin_token,'get',jsonb_build_object('id',ev));ASSERT g#>>'{state,timer,running}'='true';
  g:=public.pokeca_api(f.admin_token,'report',jsonb_build_object('id',ev,'revision',rev,'round',1,'table',1,'pairVersion',1,'result','a','sideA',6,'sideB',3));rev:=(g->>'revision')::int;
  g:=public.pokeca_api(f.admin_token,'get',jsonb_build_object('id',ev));old_round:=g#>'{state,rounds,0}';ASSERT old_round#>>'{matches,0,result}'='a' AND old_round#>>'{matches,0,deckA}'='' AND old_round#>>'{matches,0,deckB}'='';
  g:=public.pokeca_api(f.admin_token,'next',jsonb_build_object('id',ev,'revision',rev,'matches','[{"a":1,"b":2}]'::jsonb));rev:=(g->>'revision')::int;
  g:=public.pokeca_api(f.admin_token,'report',jsonb_build_object('id',ev,'revision',rev,'round',2,'table',1,'pairVersion',0,'result','b','sideA',3,'sideB',6));rev:=(g->>'revision')::int;
  g:=public.pokeca_api(f.admin_token,'finish',jsonb_build_object('id',ev,'revision',rev));rev:=(g->>'revision')::int;
  g:=public.pokeca_api(f.admin_token,'get',jsonb_build_object('id',ev));ASSERT g#>>'{state,phase}'='finished' AND g#>'{state,rounds,0}'=old_round AND g#>>'{state,rounds,1,matches,0,result}'='b';
  PERFORM public.pokeca_api(f.admin_token,'archive',jsonb_build_object('id',ev,'revision',rev));
 END LOOP;
 RAISE NOTICE 'PASS V1.0.2: optional decks, repair, timer, results, next rounds and finish in both modes';
END $$;
