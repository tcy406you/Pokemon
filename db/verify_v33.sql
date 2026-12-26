-- Read only. Run before and after migration and smoke tests; compare all 5 columns.
SELECT
 (SELECT count(*) FROM pokeca_private.accounts WHERE role='player') AS players,
 (SELECT count(*) FROM pokeca_private.events) AS events,
 (SELECT count(*) FROM pokeca_private.events WHERE archived) AS archived,
 (SELECT encode(extensions.digest(coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.id)::text,'[]'),'sha256'),'hex') FROM pokeca_private.accounts a) AS accounts_sha256,
 (SELECT encode(extensions.digest(coalesce(jsonb_agg(to_jsonb(e) ORDER BY e.id)::text,'[]'),'sha256'),'hex') FROM pokeca_private.events e) AS events_sha256;
