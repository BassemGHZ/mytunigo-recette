#!/usr/bin/env bash
# =====================================================================
# MyTunigo — copie de la PROD vers la RECETTE (structure + données anonymisées)
# Lancé par GitHub Actions (workflow « Copier la prod vers la recette »).
#
# Secrets du dépôt utilisés :
#   PROD_DB_URL, RECETTE_DB_URL : chaînes « Session pooler » copiées depuis
#       Supabase > Connect, telles quelles (avec [YOUR-PASSWORD]) ;
#   PROD_DB_PASSWORD, RECETTE_DB_PASSWORD : mots de passe des deux bases.
#
# Prod : lecture seule (pg_dump + SELECT). Recette : VIDÉE puis recréée.
# Garde-fous : identifiants comparés, et la base cible doit être vide ou
# marquée « recette » (sinon 00-preparer-recette.sql refuse).
# =====================================================================
set -euo pipefail
cd "$(dirname "$0")"

PROD_REF="fxbetakueqkzipsqvtck"
PROD_ANON="eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImZ4YmV0YWt1ZXFremlwc3F2dGNrIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODI1NDk1MjAsImV4cCI6MjA5ODEyNTUyMH0.e3RRfDjfmH4EJjRiX2UDJhyNKzhWhiHYay8wJFoQYNk"            # clé publique « anon » de la prod (déjà dans le site)
RECETTE_REF_ATTENDU="uazfknyxszdtksttzvwr"
RECETTE_ANON="eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InVhemZrbnl4c3pkdGtzdHR6dndyIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTY5MjUwOTMsImV4cCI6MjExMjUwMTA5M30.CeM3iQMH2BQX0zi8e-65wI-SXyypjsWqOoMR5PfQvw4"      # clé publique « anon » de la recette
BOITE_TEST="${BOITE_TEST:-ghezal.bassem@gmail.com}"
MDP_TEST="${MDP_TEST:-Recette2026!}"
export PGCLIENTENCODING=UTF8

titre() { echo; echo "=== $1 ==="; }
stop()  { echo; echo "::error::$1"; exit 1; }

# postgresql://postgres.REF:[YOUR-PASSWORD]@HOST:PORT/DB -> chaîne libpq sans mot de passe
conn() {
  local re='^postgres(ql)?://([^:@]+)(:[^@]*)?@([^:/]+):([0-9]+)/([A-Za-z0-9_]+)'
  [[ "$1" =~ $re ]] || stop "Chaîne de connexion non reconnue (attendu : Session pooler de Supabase)."
  echo "host=${BASH_REMATCH[4]} port=${BASH_REMATCH[5]} dbname=${BASH_REMATCH[6]} user=${BASH_REMATCH[2]} sslmode=require"
}
ref_de() { [[ "$1" =~ user=postgres\.([a-z0-9]+) ]] && echo "${BASH_REMATCH[1]}" || echo ""; }

: "${PROD_DB_URL:?secret PROD_DB_URL manquant}" "${RECETTE_DB_URL:?secret RECETTE_DB_URL manquant}"
: "${PROD_DB_PASSWORD:?secret PROD_DB_PASSWORD manquant}" "${RECETTE_DB_PASSWORD:?secret RECETTE_DB_PASSWORD manquant}"
CONN_PROD="$(conn "$PROD_DB_URL")"
CONN_REC="$(conn "$RECETTE_DB_URL")"
REF_P="$(ref_de "$CONN_PROD")"; REF_R="$(ref_de "$CONN_REC")"

titre "Vérifications"
pg_dump --version
[[ "$REF_P" == "$PROD_REF" ]] || stop "PROD_DB_URL ne pointe pas vers la prod ($REF_P)."
[[ "$REF_R" == "$RECETTE_REF_ATTENDU" ]] || stop "RECETTE_DB_URL ne pointe pas vers la recette attendue ($REF_R)."
[[ "$REF_R" != "$PROD_REF" ]] || stop "La recette pointe vers la prod."
echo "Prod    : $REF_P (lecture seule)"
echo "Recette : $REF_R (vidée puis recopiée)"

sur_prod() { PGPASSWORD="$PROD_DB_PASSWORD" "$@"; }
sur_rec()  { PGPASSWORD="$RECETTE_DB_PASSWORD" "$@"; }
adapter()  { sed -i -e "s/${PROD_REF}/${REF_R}/g" -e "s/${PROD_ANON}/${RECETTE_ANON}/g" "$1"; }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT   # les données non anonymisées ne restent pas

titre "1/5 Lecture de la structure (prod)"
sur_prod pg_dump --dbname="$CONN_PROD" --schema-only --schema=public --no-owner \
  --no-publications --no-subscriptions --file="$TMP/schema.sql"
sed -i -E '/^CREATE SCHEMA public;/d; /^COMMENT ON SCHEMA public/d; /^ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin/d; /^ALTER SCHEMA public OWNER/d' "$TMP/schema.sql"
adapter "$TMP/schema.sql"

titre "2/5 Lecture des données (prod)"
sur_prod pg_dump --dbname="$CONN_PROD" --data-only --no-owner \
  --table='public.*' --table=auth.users --table=auth.identities \
  --exclude-table-data=public.edge_rate_log --exclude-table-data=public.signup_check_log \
  --exclude-table-data=public.push_queue --exclude-table-data=public.push_subscriptions \
  --file="$TMP/data.sql"
sur_prod psql --dbname="$CONN_PROD" -X -q -v ON_ERROR_STOP=1 -f 01-generer-complements.sql -o "$TMP/complements.sql"
adapter "$TMP/complements.sql"

titre "3/5 Remise à zéro de la recette"
sur_rec psql --dbname="$CONN_REC" -X -q -v ON_ERROR_STOP=1 -f 00-preparer-recette.sql

titre "4/5 Structure, données, stockage, tâches planifiées"
LOG="$TMP/erreurs.log"
sur_rec psql --dbname="$CONN_REC" -X -q -v ON_ERROR_STOP=0 -f "$TMP/schema.sql" > /dev/null 2> "$LOG" || true
# Les journaux GitHub d'un dépôt public sont lisibles par tous : en cas
# d'erreur on n'affiche que la ligne ERROR, jamais le contexte (qui peut
# contenir une ligne de données non anonymisée).
if ! sur_rec psql --dbname="$CONN_REC" -X -q -1 -v ON_ERROR_STOP=1 -v VERBOSITY=terse \
     -c "SET session_replication_role = replica" -f "$TMP/data.sql" > /dev/null 2> "$TMP/data.err"; then
  grep -m1 -o "ERROR:.*" "$TMP/data.err" | cut -c1-200 || true
  stop "Chargement des données en échec (rien n'a été chargé)."
fi
sur_rec psql --dbname="$CONN_REC" -X -q -v ON_ERROR_STOP=0 -f "$TMP/complements.sql" > /dev/null 2>> "$LOG" || true

titre "5/5 Anonymisation"
sur_rec psql --dbname="$CONN_REC" -X -q -v ON_ERROR_STOP=1 -v boite="$BOITE_TEST" -v mdp="$MDP_TEST" -f 02-anonymiser.sql \
  || stop "Anonymisation en échec : relancer le workflow après correction."

titre "Terminé"
echo "Mot de passe de tous les comptes de test : $MDP_TEST"
NB=$(grep -c "ERROR" "$LOG" || true)
if [[ "$NB" -gt 0 ]]; then
  echo "::warning::$NB erreur(s) pendant la création de la structure (détail ci-dessous)."
  grep -B1 -A2 "ERROR" "$LOG" | head -150
else
  echo "Aucune erreur."
fi
