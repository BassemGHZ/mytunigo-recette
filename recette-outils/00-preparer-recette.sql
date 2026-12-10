-- =====================================================================
-- MyTunigo RECETTE — préparation de la base cible avant la copie.
-- Exécuté UNIQUEMENT sur la recette par copier-prod-vers-recette.ps1.
-- Remet la base à vide (schéma public, comptes, tâches planifiées) puis
-- installe les extensions utilisées par la prod.
-- =====================================================================
\set ON_ERROR_STOP on

-- Garde-fou : on ne vide jamais la prod.
-- La recette porte une marque (schéma mtg_env). Une base qui contient déjà
-- des tables sans cette marque (la prod, par exemple) est refusée.
BEGIN;
CREATE SCHEMA IF NOT EXISTS mtg_env;
CREATE TABLE IF NOT EXISTS mtg_env.marque (env text PRIMARY KEY);
REVOKE ALL ON SCHEMA mtg_env FROM anon, authenticated;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM mtg_env.marque WHERE env = 'recette') THEN
    IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public') THEN
      RAISE EXCEPTION 'Garde-fou : cette base contient des données et n''est pas marquée « recette ». Copie annulée.';
    END IF;
    INSERT INTO mtg_env.marque VALUES ('recette');
  END IF;
END $$;
COMMIT;

-- Tâches planifiées existantes
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule(jobid) FROM cron.job;
  END IF;
END $$;

-- Comptes (les sessions, identités… suivent par cascade)
DELETE FROM auth.users;

-- Schéma public : vidé puis recréé avec les droits Supabase standards
DROP SCHEMA IF EXISTS public CASCADE;
CREATE SCHEMA public;
GRANT USAGE ON SCHEMA public TO postgres, anon, authenticated, service_role;
GRANT ALL ON SCHEMA public TO postgres;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES    TO postgres, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON FUNCTIONS TO postgres, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON SEQUENCES TO postgres, anon, authenticated, service_role;

-- Extensions (mêmes emplacements que la prod)
CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA public;
CREATE EXTENSION IF NOT EXISTS pgcrypto   WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS pg_net     WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS pg_cron;
