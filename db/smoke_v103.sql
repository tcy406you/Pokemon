-- Isolated CI: calendar metadata and linked manual roster.
DO $$
DECLARE f public.v39_fixture%rowtype; g jsonb; sid bigint; ev bigint; p jsonb; d text; denied boolean; v jsonb;
BEGIN
 SELECT * INTO f FROM public.v39_fixture;
 d:=to_char((now() at time zone 'Asia/Tokyo')+interval '3 days','YYYY-MM-DD');
 p:=jsonb_build_object('title','Calendar 103','location','Kanda','locationDetail','Room A','venueUrl','https://example.com/room','plannedCount',12,'startAt',d||'T13:00','endAt',d||'T17:00','feeEnabled',false,'feeYen',0);
 FOR v IN SELECT value FROM jsonb_array_elements('[1,33,1.5,"12"]'::jsonb) LOOP
  denied:=false;BEGIN PERFORM public.pokeca_api(f.admin_token,'schedule_save',p||jsonb_build_object('plannedCount',v));EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true;END;ASSERT denied;
 END LOOP;
 denied:=false;BEGIN PERFORM public.pokeca_api(f.admin_token,'schedule_save',p||jsonb_build_object('venueUrl','javascript:alert(1)'));EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true;END;ASSERT denied;
 g:=public.pokeca_api(f.admin_token,'schedule_save',p);sid:=(g->>'id')::bigint;
 g:=public.pokeca_api(f.player_token,'schedule_get',jsonb_build_object('scheduleId',sid));ASSERT g#>>'{event,plannedCount}'='12' AND g#>>'{event,locationDetail}'='Room A' AND g#>>'{event,venueUrl}'='https://example.com/room';
 PERFORM public.pokeca_api(f.player_token,'schedule_rsvp',jsonb_build_object('scheduleId',sid,'revision',1,'status','yes','consent',true,'confirmed',true));
 PERFORM public.pokeca_api(f.admin_token,'schedule_save',p||jsonb_build_object('scheduleId',sid,'revision',1,'locationDetail','Room B'));
 g:=public.pokeca_api(f.player_token,'schedule_get',jsonb_build_object('scheduleId',sid));ASSERT g#>>'{event,status}'='reconfirm' AND g#>>'{event,revision}'='2';
 p:=jsonb_build_object('scheduleId',sid,'scheduleRevision',2,'rosterMode','manual','mode','casual','title','ignored','count',2,'rounds',2,'minutes',25,'players','[{"name":"Calendar A","twitterId":"calendar_a"},{"name":"Calendar B","twitterId":"calendar_b"}]'::jsonb);
 denied:=false;BEGIN PERFORM public.pokeca_api(f.player_token,'create',p);EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true;END;ASSERT denied;
 g:=public.pokeca_api(f.admin_token,'create',p);ev:=(g->>'id')::bigint;
 g:=public.pokeca_api(f.admin_token,'get',jsonb_build_object('id',ev));ASSERT g#>>'{state,settings,title}'='Calendar 103' AND g#>>'{state,settings,count}'='2';
 ASSERT (SELECT tournament_id=ev FROM pokeca_private.scheduled_events WHERE id=sid);
 ASSERT (SELECT count(*)=1 FROM pokeca_private.event_responses WHERE schedule_id=sid);
 RAISE NOTICE 'PASS 1.0.3 calendar metadata, validation, consent preservation and linked manual roster';
END $$;
