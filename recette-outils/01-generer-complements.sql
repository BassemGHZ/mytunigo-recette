-- =====================================================================
-- MyTunigo — à lancer en LECTURE sur la PROD (psql -At) : produit le SQL des
-- éléments que pg_dump ne copie pas avec le schéma public :
--   1. les espaces de stockage (buckets) ;
--   2. les règles d'accès du stockage (storage.objects) ;
--   3. les tâches planifiées (pg_cron).
--   4. les déclencheurs posés sur auth.users.
-- Le script PowerShell remplace ensuite l'adresse et la clé de la prod par
-- celles de la recette dans le résultat.
-- =====================================================================
\pset format unaligned
\pset tuples_only on

SELECT '-- 1. Buckets';
SELECT format('INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types) VALUES (%L, %L, %s, %s, %s) ON CONFLICT (id) DO UPDATE SET public = EXCLUDED.public, file_size_limit = EXCLUDED.file_size_limit, allowed_mime_types = EXCLUDED.allowed_mime_types;',
              id, name, CASE WHEN public THEN 'true' ELSE 'false' END, coalesce(file_size_limit::text, 'NULL'),
              coalesce(quote_literal(allowed_mime_types::text) || '::text[]', 'NULL'))
FROM storage.buckets ORDER BY id;

SELECT '-- 2. Règles du stockage';
SELECT format('DROP POLICY IF EXISTS %I ON storage.objects;', policyname) || E'\n' ||
       format('CREATE POLICY %I ON storage.objects AS %s FOR %s TO %s%s%s;',
              policyname, permissive, cmd,
              array_to_string(roles, ', '),
              CASE WHEN qual IS NOT NULL THEN ' USING (' || qual || ')' ELSE '' END,
              CASE WHEN with_check IS NOT NULL THEN ' WITH CHECK (' || with_check || ')' ELSE '' END)
FROM pg_policies WHERE schemaname = 'storage' AND tablename = 'objects' ORDER BY policyname;

SELECT '-- 3. Tâches planifiées';
SELECT 'SELECT cron.unschedule(jobname) FROM cron.job;';
SELECT format('SELECT cron.schedule(%L, %L, %L);', jobname, schedule, command)
FROM cron.job WHERE active ORDER BY jobid;

SELECT '-- 4. Déclencheurs sur les comptes (auth.users : création du profil, etc.)';
SELECT format('DROP TRIGGER IF EXISTS %I ON %I.%I;', t.tgname, n.nspname, c.relname) || E'\n' || pg_get_triggerdef(t.oid) || ';'
FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE NOT t.tgisinternal AND n.nspname = 'auth' ORDER BY t.tgname;
