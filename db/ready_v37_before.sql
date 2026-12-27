-- Disposable CI database only; prepare a real ready-stage event before the migration.
create table public.v37_ready_fixture(token text not null,event_id bigint not null,original_state jsonb not null,original_revision integer not null);
DO $$
DECLARE t text; c jsonb; e bigint; a jsonb; i int;
BEGIN
 PERFORM pokeca_private.set_admin('v37readyadmin','ReadyAdmin123456');
 t:=public.pokeca_login('admin','v37readyadmin','ReadyAdmin123456')->>'token';
 ASSERT t IS NOT NULL;
 c:=public.pokeca_api(t,'create',jsonb_build_object('title','Ready stage migration fixture','mode','casual','count',2,'rounds',4,'minutes',25,'players','[{"name":"Ready A","twitterId":"v37readya"},{"name":"Ready B","twitterId":"v37readyb"}]'::jsonb));
 e:=(c->>'id')::bigint;
 INSERT INTO public.v37_ready_fixture SELECT t,e,state,revision FROM pokeca_private.events WHERE id=e;
END $$;
