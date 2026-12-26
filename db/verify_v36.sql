-- Read-only comparison across v3.5 -> v3.6. Ignore only new setup columns.
SELECT
 (SELECT count(*) FROM pokeca_private.accounts WHERE role='player') AS players,
 (SELECT count(*) FROM pokeca_private.events) AS events,
 (SELECT count(*) FROM pokeca_private.events WHERE archived) AS archived,
 (SELECT encode(extensions.digest(coalesce(jsonb_agg(to_jsonb(a)-'password_setup_required'-'setup_expires_at' ORDER BY a.id)::text,'[]'),'sha256'),'hex') FROM pokeca_private.accounts a) AS accounts_sha256,
 (SELECT encode(extensions.digest(coalesce(jsonb_agg(to_jsonb(e) ORDER BY e.id)::text,'[]'),'sha256'),'hex') FROM pokeca_private.events e) AS events_sha256,
 (SELECT count(*) FROM pokeca_private.my_decks) AS decks,
 (SELECT encode(extensions.digest(coalesce(jsonb_agg(to_jsonb(d) ORDER BY d.id)::text,'[]'),'sha256'),'hex') FROM pokeca_private.my_decks d) AS decks_sha256;
