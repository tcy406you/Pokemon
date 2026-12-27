-- Disposable CI only: create pre-upgrade ready event.
create table public.v38_ready_fixture(token text not null,event_id bigint not null,original_state jsonb not null,original_revision integer not null,account_hash text not null,deck_hash text not null);
DO $$
DECLARE t text; c jsonb; e bigint;
BEGIN
 PERFORM pokeca_private.set_admin('v38readyadmin','ReadyAdmin123456');
 t:=public.pokeca_login('admin','v38readyadmin','ReadyAdmin123456')->>'token';
 c:=public.pokeca_api(t,'create',jsonb_build_object('title','Ready before calendar','mode','casual','count',2,'rounds',4,'minutes',25,'players','[{"name":"Ready A","twitterId":"v38readya"},{"name":"Ready B","twitterId":"v38readyb"}]'::jsonb));
 e:=(c->>'id')::bigint;
 INSERT INTO public.v38_ready_fixture SELECT t,e,state,revision,(select md5(coalesce(jsonb_agg(to_jsonb(ac) order by ac.id)::text,'[]')) from pokeca_private.accounts ac),(select md5(coalesce(jsonb_agg(to_jsonb(d) order by d.id)::text,'[]')) from pokeca_private.my_decks d) FROM pokeca_private.events WHERE id=e;
END $$;
