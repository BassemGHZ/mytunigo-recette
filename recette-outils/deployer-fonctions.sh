#!/usr/bin/env bash
# =====================================================================
# MyTunigo — copie des fonctions serveur (Edge Functions) PROD -> RECETTE
# Lancé par GitHub Actions (workflow « Déployer les fonctions en recette »).
#
# 1. Télécharge le code des fonctions de la prod (lecture seule).
# 2. Remplace l'adresse et la clé de la prod par celles de la recette.
# 3. Pose les secrets de la recette (valeurs fixes + secrets GitHub FN_*).
# 4. Déploie toutes les fonctions sur la recette. Jamais sur la prod.
#
# Secrets GitHub utilisés :
#   SUPABASE_PROD_READ_TOKEN jeton Supabase limité au projet PROD, lecture
#                          des Edge Functions seulement (sert au téléchargement)
#   SUPABASE_ACCESS_TOKEN  jeton Supabase limité au projet RECETTE, écriture
#                          des Edge Functions et des secrets (sert au déploiement)
#   FN_RESEND_API_KEY      clé Resend « MyTunigo Recette »
#   FN_SB_SERVICE_ROLE_KEY clé service_role du projet de RECETTE
#   FN_GROQ_API_KEY        clé Groq (Aliya)
#   FN_GROQ_MODEL          (facultatif) modèle Groq, sinon celui du code
# =====================================================================
set -euo pipefail
cd "$(dirname "$0")"

PROD_REF="fxbetakueqkzipsqvtck"
REC_REF="uazfknyxszdtksttzvwr"
PROD_ANON="eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImZ4YmV0YWt1ZXFremlwc3F2dGNrIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODI1NDk1MjAsImV4cCI6MjA5ODEyNTUyMH0.e3RRfDjfmH4EJjRiX2UDJhyNKzhWhiHYay8wJFoQYNk"
REC_ANON="eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InVhemZrbnl4c3pkdGtzdHR6dndyIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTY5MjUwOTMsImV4cCI6MjExMjUwMTA5M30.CeM3iQMH2BQX0zi8e-65wI-SXyypjsWqOoMR5PfQvw4"
SB="npx --yes supabase@latest"
export SUPABASE_YES=1

titre() { echo; echo "=== $1 ==="; }
stop()  { echo "::error::$1"; exit 1; }
: "${SUPABASE_ACCESS_TOKEN:?secret SUPABASE_ACCESS_TOKEN manquant}"
: "${SUPABASE_PROD_READ_TOKEN:?secret SUPABASE_PROD_READ_TOKEN manquant}"
[[ "$REC_REF" != "$PROD_REF" ]] || stop "La recette pointe vers la prod."

WD="$(mktemp -d)"; trap 'rm -rf "$WD"' EXIT
mkdir -p "$WD/supabase"
printf 'project_id = "mytunigo-recette"\n\n[functions.ical-export]\nverify_jwt = false\n' > "$WD/supabase/config.toml"

titre "1/4 Téléchargement des fonctions de la prod (lecture seule)"
SUPABASE_ACCESS_TOKEN="$SUPABASE_PROD_READ_TOKEN" $SB functions download --use-api --remote="$PROD_REF" --workdir "$WD"
FN="$WD/supabase/functions"
ls "$FN"

titre "2/4 Adaptation à la recette"
grep -rl -e "$PROD_REF" -e "$PROD_ANON" "$FN" | while read -r f; do
  sed -i -e "s/${PROD_REF}/${REC_REF}/g" -e "s/${PROD_ANON}/${REC_ANON}/g" "$f"
  echo "adapté : ${f#$FN/}"
done || true
NEEDED=$(grep -rhoE "Deno\.env\.get\(\s*[\"']([A-Z0-9_]+)[\"']" "$FN" | sed -E "s/.*[\"']([A-Z0-9_]+)[\"'].*/\1/" | grep -v '^SUPABASE_' | sort -u)
echo "Secrets lus par le code : $(echo $NEEDED)"

titre "3/4 Secrets de la recette"
ENVF="$WD/secrets.env"; : > "$ENVF"
pose() { if [[ -n "${2:-}" ]]; then printf '%s=%s\n' "$1" "$2" >> "$ENVF"; fi; }
pose SITE_URL        "https://recette.mytunigo.com"
pose ADMIN_EMAIL     "recette@mytunigo.com"
pose SUPPORT_EMAIL   "recette@mytunigo.com"
pose RESEND_FROM     "MyTunigo Recette <noreply@mytunigo.com>"
pose VAPID_SUBJECT   "mailto:recette@mytunigo.com"
pose RESEND_API_KEY      "${FN_RESEND_API_KEY:-}"
pose SB_SERVICE_ROLE_KEY "${FN_SB_SERVICE_ROLE_KEY:-}"
pose GROQ_API_KEY        "${FN_GROQ_API_KEY:-}"
pose GROQ_MODEL          "${FN_GROQ_MODEL:-}"
EXISTANTS=$($SB secrets list --remote="$REC_REF" -o json 2>/dev/null | grep -oE '"name": *"[A-Z0-9_]+"' | sed -E 's/.*"([A-Z0-9_]+)"$/\1/' || true)
if ! grep -qx "VAPID_PRIVATE_KEY" <<<"$EXISTANTS"; then
  echo "Nouvelles clés de notifications (VAPID) pour la recette"
  V=$(npx --yes web-push generate-vapid-keys --json)
  pose VAPID_PUBLIC_KEY  "$(sed -E 's/.*"publicKey":"([^"]+)".*/\1/' <<<"$V")"
  pose VAPID_PRIVATE_KEY "$(sed -E 's/.*"privateKey":"([^"]+)".*/\1/' <<<"$V")"
fi
$SB secrets set --env-file "$ENVF" --remote="$REC_REF" > /dev/null
echo "Secrets posés : $(cut -d= -f1 "$ENVF" | tr '\n' ' ')"
TOUS=$( (echo "$EXISTANTS"; cut -d= -f1 "$ENVF") | sort -u)
MANQUE=$(comm -23 <(echo "$NEEDED") <(echo "$TOUS") || true)
[[ -n "$MANQUE" ]] && echo "::warning::Secrets lus par le code mais absents en recette : $(echo $MANQUE)"

titre "4/4 Déploiement sur la recette ($REC_REF)"
$SB functions deploy --use-api --remote="$REC_REF" --workdir "$WD" --jobs 4
titre "Terminé"
echo "Fonctions de la recette en place. Rien n'a été modifié sur la prod."
