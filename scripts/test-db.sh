#!/usr/bin/env bash
# Ejecuta las pruebas de seguridad de la base de datos sobre PostgreSQL.
# Cada fichero de pruebas se ejecuta en una base limpia con el stub de Supabase
# y todas las migraciones. Falla si alguna prueba falla.
#
# Uso: PGURL=postgres://postgres:postgres@localhost:5432 scripts/test-db.sh
set -euo pipefail
cd "$(dirname "$0")/.."
PGURL="${PGURL:-postgres://postgres@localhost:5432}"
DB="cv_test_$$"
status=0
for test in supabase/tests/0[0-9][1-9]_*.sql; do
  psql "$PGURL/postgres" -qc "drop database if exists $DB" -c "create database $DB" >/dev/null
  psql "$PGURL/$DB" -q -v ON_ERROR_STOP=1 -f supabase/tests/000_stub_supabase_solo_pruebas.sql >/dev/null
  for m in supabase/migrations/*.sql; do
    if ! err=$(psql "$PGURL/$DB" -q -v ON_ERROR_STOP=1 -f "$m" 2>&1 >/dev/null); then
      echo "La migracion $m ha fallado:"; echo "$err"; exit 1
    fi
  done
  echo "== $test"
  out=$(psql "$PGURL/$DB" -q -v ON_ERROR_STOP=1 -f "$test" 2>&1)
  echo "$out"
  fails=$(psql "$PGURL/$DB" -tAc "select count(*) from t_results where not ok")
  total=$(psql "$PGURL/$DB" -tAc "select count(*) from t_results")
  [ "$fails" = "0" ] && [ "$total" != "0" ] || status=1
  psql "$PGURL/postgres" -qc "drop database $DB" >/dev/null
done
exit $status
