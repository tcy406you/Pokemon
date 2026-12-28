-- Disposable CI only: legacy scheduled event and consent, plus ready tournament.
create table public.v39_fixture(admin_token text not null,player_token text not null,schedule_id bigint not null,tournament_id bigint not null,original_schedule jsonb not null,original_response jsonb not null,original_event jsonb not null);
DO $$
DECLARE at text; pt text; c jsonb; sid bigint; ev bigint; day_text text;
BEGIN
 PERFORM pokeca_private.set_admin('v39admin','ReadyAdmin123456');
 at:=public.pokeca_login('admin','v39admin','ReadyAdmin123456')->>'token';
 c:=public.pokeca_api(at,'user_invite',jsonb_build_object('name','V39 A','twitterId','v39player'));
 pt:=public.pokeca_set_password('v39player',c#>>'{credentials,0,password}','PlayerPassword2026')->>'token';
 ASSERT pt IS NOT NULL AND at IS NOT NULL;
 day_text:=to_char((now() at time zone 'Asia/Tokyo')+interval '2 days','YYYY-MM-DD');
 c:=public.pokeca_api(at,'schedule_save',jsonb_build_object('title','Legacy event','location','Room','startAt',day_text||'T13:00','endAt',day_text||'T16:00','items','Legacy items','eligibility','Legacy qualification','prohibitions','Legacy prohibitions','disclaimer','Legacy notes'));
 sid:=(c->>'id')::bigint;
 PERFORM public.pokeca_api(pt,'schedule_rsvp',jsonb_build_object('scheduleId',sid,'revision',1,'status','yes','consent',true));
 c:=public.pokeca_api(at,'create',jsonb_build_object('title','Ready before v39','mode','casual','count',2,'rounds',4,'minutes',25,'players','[{"name":"V39 A","twitterId":"v39player"},{"name":"V39 B","twitterId":"v39playerb"}]'::jsonb)); ev:=(c->>'id')::bigint;
 INSERT INTO public.v39_fixture SELECT at,pt,sid,ev,(select to_jsonb(sc) from pokeca_private.scheduled_events sc where sc.id=sid),(select to_jsonb(r) from pokeca_private.event_responses r where r.schedule_id=sid),(select to_jsonb(e) from pokeca_private.events e where e.id=ev);
END $$;
