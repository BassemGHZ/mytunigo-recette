#!/usr/bin/env bash
# MyTunigo — vérifie les 4 secrets sans rien modifier : connexion en lecture
# seule à chaque base, identifiant du projet, nombre de tables publiques.
set -uo pipefail
PROD_REF="fxbetakueqkzipsqvtck"; RECETTE_REF="uazfknyxszdtksttzvwr"
conn() {
  local re='^postgres(ql)?://([^:@]+)(:[^@]*)?@([^:/]+):([0-9]+)/([A-Za-z0-9_]+)'
  [[ "$1" =~ $re ]] || { echo ""; return; }
  echo "host=${BASH_REMATCH[4]} port=${BASH_REMATCH[5]} dbname=${BASH_REMATCH[6]} user=${BASH_REMATCH[2]} sslmode=require connect_timeout=15"
}
ok=1
tester() { # libellé  url  mot_de_passe  ref_attendu
  echo; echo "=== $1 ==="
  if [[ -z "$2" ]]; then echo "::error::$1 : secret URL vide ou absent"; ok=0; return; fi
  if [[ -z "$3" ]]; then echo "::error::$1 : secret PASSWORD vide ou absent"; ok=0; return; fi
  local c; c="$(conn "$2")"
  if [[ -z "$c" ]]; then echo "::error::$1 : URL non reconnue (attendu : chaîne Session pooler de Supabase)"; ok=0; return; fi
  if [[ "$c" != *"user=postgres.$4 "* ]]; then echo "::error::$1 : l'URL ne pointe pas vers le projet $4"; ok=0; return; fi
  if [[ "$c" != *"port=5432 "* ]]; then echo "::warning::$1 : port différent de 5432 (prendre « Session pooler », pas « Transaction pooler »)"; fi
  echo "Projet : $4 — serveur : $(sed -E 's/.*host=([^ ]+).*/\1/' <<<"$c")"
  if out=$(PGPASSWORD="$3" psql "$c" -X -At -v ON_ERROR_STOP=1 -c "SET default_transaction_read_only = on; SELECT 'tables publiques : ' || count(*) FROM pg_tables WHERE schemaname = 'public'" 2>&1); then
    echo "Connexion OK — $out"
  else
    echo "::error::$1 : connexion refusée — $(grep -o 'FATAL.*\|error.*' <<<"$out" | head -1 | cut -c1-160)"; ok=0
  fi
}
tester "PROD"    "${PROD_DB_URL:-}"    "${PROD_DB_PASSWORD:-}"    "$PROD_REF"
tester "RECETTE" "${RECETTE_DB_URL:-}" "${RECETTE_DB_PASSWORD:-}" "$RECETTE_REF"
echo
[[ $ok -eq 1 ]] && echo "Les 4 secrets sont bons." || { echo "::error::Au moins un secret est à corriger (voir ci-dessus)."; exit 1; }
