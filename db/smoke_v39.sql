-- Disposable CI only: preserve historical terms, validate fee and server-enforced rules.
DO $$
DECLARE f public.v39_fixture%rowtype; g jsonb; c jsonb; payload jsonb; sid bigint; rev int; denied boolean; day_text text; val jsonb;
BEGIN
 SELECT * INTO f FROM public.v39_fixture;
 ASSERT (SELECT to_jsonb(sc)-'fee_yen'=f.original_schedule AND sc.fee_yen IS NULL FROM pokeca_private.scheduled_events sc WHERE sc.id=f.schedule_id);
 ASSERT (SELECT to_jsonb(r)=f.original_response FROM pokeca_private.event_responses r WHERE r.schedule_id=f.schedule_id);
 ASSERT (SELECT to_jsonb(e)=f.original_event FROM pokeca_private.events e WHERE e.id=f.tournament_id);
 g:=public.pokeca_api(f.player_token,'schedule_get',jsonb_build_object('scheduleId',f.schedule_id)); ASSERT g#>>'{event,status}'='yes' AND g#>>'{event,items}'='Legacy items' AND g#>'{event,feeYen}'='null'::jsonb;
 day_text:=to_char((now() at time zone 'Asia/Tokyo')+interval '2 days','YYYY-MM-DD');
 payload:=jsonb_build_object('title','Fee test','location','Room','startAt',day_text||'T13:00','endAt',day_text||'T16:00','items','tampered','eligibility','tampered','prohibitions','tampered','disclaimer','tampered');
 denied:=false; BEGIN PERFORM public.pokeca_api(f.admin_token,'schedule_save',payload); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
 FOR val IN SELECT value FROM jsonb_array_elements('[0,-1,1.5,1000001,"500",null]'::jsonb) LOOP
  denied:=false; BEGIN PERFORM public.pokeca_api(f.admin_token,'schedule_save',payload||jsonb_build_object('feeEnabled',true,'feeYen',val)); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
 END LOOP;
 denied:=false; BEGIN PERFORM public.pokeca_api(f.admin_token,'schedule_save',payload||jsonb_build_object('feeEnabled',false,'feeYen',500)); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
 c:=public.pokeca_api(f.admin_token,'schedule_save',payload||jsonb_build_object('feeEnabled',false,'feeYen',0));sid:=(c->>'id')::bigint;
 g:=public.pokeca_api(f.player_token,'schedule_get',jsonb_build_object('scheduleId',sid));ASSERT g#>>'{event,feeYen}'='0';ASSERT g#>>'{event,items}'=E'レギュレーションに沿った60枚デッキ\nダメカン（ダメージカウンター）\n各種マーカー\nポケモンコイン\nスマートフォン';ASSERT position('満18歳以上' in g#>>'{event,eligibility}')>0;ASSERT position('カードの売買・交換' in g#>>'{event,prohibitions}')>0;ASSERT position('身分証明書' in g#>>'{event,disclaimer}')>0;ASSERT position('tampered' in g::text)=0;
 denied:=false; BEGIN PERFORM public.pokeca_api(f.player_token,'schedule_rsvp',jsonb_build_object('scheduleId',sid,'revision',1,'status','yes','consent',true)); EXCEPTION WHEN SQLSTATE 'P0001' THEN denied:=true; END; ASSERT denied;
 PERFORM public.pokeca_api(f.player_token,'schedule_rsvp',jsonb_build_object('scheduleId',sid,'revision',1,'status','yes','consent',true,'confirmed',true));
 PERFORM public.pokeca_api(f.admin_token,'schedule_save',payload||jsonb_build_object('scheduleId',sid,'revision',1,'feeEnabled',true,'feeYen',500));
 g:=public.pokeca_api(f.player_token,'schedule_get',jsonb_build_object('scheduleId',sid));ASSERT g#>>'{event,status}'='reconfirm' AND g#>>'{event,feeYen}'='500';rev:=(g#>>'{event,revision}')::int;ASSERT rev=2;
 PERFORM public.pokeca_api(f.player_token,'schedule_rsvp',jsonb_build_object('scheduleId',sid,'revision',rev,'status','yes','consent',true,'confirmed',true));
 ASSERT (SELECT consent_snapshot->>'feeYen'='500' FROM pokeca_private.event_responses r WHERE r.schedule_id=sid);
 PERFORM public.pokeca_api(f.admin_token,'schedule_save',payload||jsonb_build_object('scheduleId',sid,'revision',rev,'feeEnabled',true,'feeYen',500));
 g:=public.pokeca_api(f.player_token,'schedule_get',jsonb_build_object('scheduleId',sid));ASSERT g#>>'{event,status}'='yes' AND g#>>'{event,revision}'='2';
 PERFORM public.pokeca_api(f.admin_token,'schedule_save',payload||jsonb_build_object('scheduleId',f.schedule_id,'revision',1,'feeEnabled',true,'feeYen',500));
 g:=public.pokeca_api(f.player_token,'schedule_get',jsonb_build_object('scheduleId',f.schedule_id));ASSERT g#>>'{event,status}'='reconfirm' AND g#>>'{event,feeYen}'='500';
 ASSERT (SELECT to_jsonb(r)=f.original_response FROM pokeca_private.event_responses r WHERE r.schedule_id=f.schedule_id);
 RAISE NOTICE 'PASS V3.9: legacy data and consent retained, fixed policy, free/paid validation, double consent, fee changes and reconfirmation';
END $$;
