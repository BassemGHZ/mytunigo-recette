-- =====================================================================
-- MyTunigo RECETTE — anonymisation après copie de la prod
-- Exécuté UNIQUEMENT sur la base de recette, par copier-prod-vers-recette.ps1
-- (le script refuse de tourner si la cible est la prod).
--
-- Principe : on garde la structure, les annonces, les prix, les dates et les
-- montants (utiles pour tester), on remplace tout ce qui identifie une
-- personne. Tous les e-mails deviennent des alias de la boîte de test
-- (:'boite' = ghezal.bassem@gmail.com par défaut -> ghezal.bassem+u1@gmail.com …)
-- pour que les e-mails de recette n'atteignent jamais un vrai client.
-- Mot de passe commun de tous les comptes : :'mdp'
-- =====================================================================
SET session_replication_role = replica;   -- pas de déclencheurs (verrous d'identité, notifications…)

BEGIN;

-- Numérotation stable des comptes
CREATE TEMP TABLE _u AS
SELECT id, row_number() OVER (ORDER BY created_at, id) AS n,
       coalesce(raw_app_meta_data->>'role','') = 'admin' AS is_admin
FROM auth.users;

CREATE TEMP TABLE _mail AS
SELECT id, n, is_admin,
       split_part(:'boite','@',1) || '+' || CASE WHEN is_admin THEN 'admin' || n ELSE 'u' || n END
       || '@' || split_part(:'boite','@',2) AS email
FROM _u;

-- ---------- Comptes (auth) ----------
UPDATE auth.users u SET
  email = m.email,
  encrypted_password = extensions.crypt(:'mdp', extensions.gen_salt('bf')),
  email_confirmed_at = coalesce(u.email_confirmed_at, now()),
  phone = NULL, phone_confirmed_at = NULL,
  raw_user_meta_data = jsonb_build_object(
      'first_name', CASE WHEN m.is_admin THEN 'Admin' ELSE 'Prénom' || m.n END,
      'last_name', 'Test', 'email', m.email, 'email_verified', true),
  confirmation_token = '', recovery_token = '', email_change = '', email_change_token_new = '',
  email_change_token_current = '', phone_change = '', phone_change_token = '', reauthentication_token = ''
FROM _mail m WHERE m.id = u.id;

-- Les connexions Google / Facebook ne servent pas en recette : on garde
-- seulement l'identité « e-mail » (en la créant si besoin).
DELETE FROM auth.identities WHERE provider <> 'email';
UPDATE auth.identities i SET
  identity_data = jsonb_build_object('sub', i.user_id::text, 'email', m.email, 'email_verified', true),
  provider_id = i.user_id::text
FROM _mail m WHERE m.id = i.user_id;
INSERT INTO auth.identities (provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
SELECT m.id::text, m.id, jsonb_build_object('sub', m.id::text, 'email', m.email, 'email_verified', true),
       'email', now(), now(), now()
FROM _mail m
WHERE NOT EXISTS (SELECT 1 FROM auth.identities i WHERE i.user_id = m.id AND i.provider = 'email');

DELETE FROM auth.sessions;
DELETE FROM auth.refresh_tokens;
DELETE FROM auth.mfa_factors;

-- ---------- Profils ----------
UPDATE public.profiles p SET
  email = m.email,
  first_name = CASE WHEN m.is_admin THEN 'Admin' ELSE 'Prénom' || m.n END,
  last_name = 'Test',
  phone = '+21620' || lpad(m.n::text, 6, '0'),
  birthdate = CASE WHEN p.birthdate IS NULL THEN NULL ELSE date '1990-01-01' END,
  avatar_url = NULL, photo = NULL,
  bio = CASE WHEN p.bio IS NULL THEN NULL ELSE 'Bio de test.' END
FROM _mail m WHERE m.id = p.id;

-- ---------- Annonces et excursions ----------
UPDATE public.annonces a SET
  contact_firstname = 'Hôte', contact_lastname = 'Test',
  contact_email = coalesce((SELECT email FROM _mail WHERE id = a.user_id), split_part(:'boite','@',1) || '+contact@' || split_part(:'boite','@',2)),
  contact_phone = '+21620999999',
  address = CASE WHEN a.address IS NULL THEN NULL ELSE 'Adresse de test' END,
  lat = round(a.lat::numeric, 2), lng = round(a.lng::numeric, 2),
  pending_changes = CASE WHEN a.pending_changes IS NULL THEN NULL
                         ELSE a.pending_changes - 'contact_email' - 'contact_phone' - 'contact_firstname' - 'contact_lastname' - 'address' END;

UPDATE public.excursions e SET
  contact_firstname = 'Prestataire', contact_lastname = 'Test',
  contact_email = coalesce((SELECT email FROM _mail WHERE id = e.owner_id), split_part(:'boite','@',1) || '+contact@' || split_part(:'boite','@',2)),
  contact_phone = '+21620999998',
  address = CASE WHEN e.address IS NULL THEN NULL ELSE 'Adresse de test' END,
  lat = round(e.lat::numeric, 2), lng = round(e.lng::numeric, 2);

-- ---------- Coordonnées bancaires ----------
UPDATE public.payout_accounts SET
  holder_name = 'Titulaire Test',
  iban = 'TN5900000000000000000000',
  bic = CASE WHEN bic IS NULL THEN NULL ELSE 'TESTTNTT' END,
  bank_name = CASE WHEN bank_name IS NULL THEN NULL ELSE 'Banque de test' END;

-- ---------- Textes libres ----------
UPDATE public.messages SET content = 'Message de test.';
UPDATE public.reservations SET notes = CASE WHEN notes IS NULL THEN NULL ELSE 'Note de test.' END;
UPDATE public.excursion_bookings SET notes = CASE WHEN notes IS NULL THEN NULL ELSE 'Note de test.' END;
UPDATE public.reservation_excursions SET notes = CASE WHEN notes IS NULL THEN NULL ELSE 'Note de test.' END;
UPDATE public.avis SET comment = CASE WHEN comment IS NULL THEN NULL ELSE 'Avis de test.' END;
UPDATE public.guest_reviews SET comment = CASE WHEN comment IS NULL THEN NULL ELSE 'Avis de test.' END;
UPDATE public.host_cancellation_requests SET details = 'Détails de test (anonymisés).', admin_note = NULL;
UPDATE public.profile_change_requests SET
  old_first_name = 'Ancien', old_last_name = 'Test', new_first_name = 'Nouveau', new_last_name = 'Test',
  old_phone = CASE WHEN old_phone IS NULL THEN NULL ELSE '+21620000000' END,
  new_phone = CASE WHEN new_phone IS NULL THEN NULL ELSE '+21620000001' END,
  old_birthdate = CASE WHEN old_birthdate IS NULL THEN NULL ELSE date '1990-01-01' END,
  new_birthdate = CASE WHEN new_birthdate IS NULL THEN NULL ELSE date '1990-01-02' END,
  reason = CASE WHEN reason IS NULL THEN NULL ELSE 'Motif de test.' END, admin_note = NULL;
UPDATE public.deletion_requests SET
  host_email = CASE WHEN host_email IS NULL THEN NULL ELSE split_part(:'boite','@',1) || '+suppression@' || split_part(:'boite','@',2) END,
  reason = CASE WHEN reason IS NULL THEN NULL ELSE 'Motif de test.' END, details = NULL, admin_note = NULL;
UPDATE public.admin_transfers SET bank_ref = CASE WHEN bank_ref IS NULL THEN NULL ELSE 'REF-TEST' END,
  note = CASE WHEN note IS NULL THEN NULL ELSE 'Note de test.' END;

-- ---------- Journaux et abonnements : vidés ----------
TRUNCATE public.edge_rate_log, public.signup_check_log, public.push_queue, public.push_subscriptions;

-- Calendriers externes : les URLs Airbnb / Booking de la prod ne sont pas
-- reprises (la recette ne doit pas importer les vrais calendriers).
DELETE FROM public.blocked_dates WHERE source IS NOT NULL;
DELETE FROM public.calendar_imports;
-- Liens d'export : nouveaux jetons (ceux de la prod restent secrets)
UPDATE public.calendar_export_tokens SET token = encode(extensions.gen_random_bytes(24), 'hex');

COMMIT;
SET session_replication_role = origin;

-- Liste des comptes de test (affichée à la fin du script)
\echo ''
\echo '=== Comptes de test (mot de passe commun) ==='
SELECT m.email,
       CASE WHEN m.is_admin THEN 'admin' ELSE '' END AS role,
       (SELECT count(*) FROM public.annonces a WHERE a.user_id = m.id) AS annonces,
       (SELECT count(*) FROM public.excursions e WHERE e.owner_id = m.id) AS excursions,
       (SELECT count(*) FROM public.reservations r WHERE r.guest_id = m.id) AS sejours_reserves
FROM _mail m ORDER BY m.n;
