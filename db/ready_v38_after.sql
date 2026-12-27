-- Disposable CI only: verify no data mutation by calendar upgrade.
DO $$
DECLARE f public.v38_ready_fixture%rowtype; g jsonb;
BEGIN
 SELECT * INTO f FROM public.v38_ready_fixture;
 ASSERT (SELECT state=f.original_state AND revision=f.original_revision FROM pokeca_private.events WHERE id=f.event_id);
 ASSERT (SELECT md5(coalesce(jsonb_agg(to_jsonb(ac) ORDER BY ac.id)::text,'[]')) FROM pokeca_private.accounts ac)=f.account_hash;
 ASSERT (SELECT md5(coalesce(jsonb_agg(to_jsonb(d) ORDER BY d.id)::text,'[]')) FROM pokeca_private.my_decks d)=f.deck_hash;
 g:=public.pokeca_api(f.token,'get',jsonb_build_object('id',f.event_id));
 ASSERT g#>>'{state,settings,count}'='2';
 PERFORM public.pokeca_api(f.token,'cancel_ready',jsonb_build_object('id',f.event_id,'revision',g->'revision'));
 RAISE NOTICE 'PASS V3.8: prepared event, account hashes and decks preserved across upgrade';
END $$;
