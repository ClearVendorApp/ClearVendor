#!/usr/bin/env bash
# Une las migraciones en ficheros para pegarlos en Supabase > SQL Editor.
#  - instalar_en_supabase.sql: todas (proyecto vacio).
#  - actualizar_NNN_*.sql: solo una migracion (proyecto ya instalado).
# CI comprueba que estan al dia: si cambias una migracion, ejecuta este script.
set -euo pipefail
cd "$(dirname "$0")/.."
out=supabase/instalar/instalar_en_supabase.sql
{
  echo "-- ========================================================================="
  echo "-- CLEARVENDOR - INSTALACION COMPLETA DE LA BASE DE DATOS"
  echo "-- Fichero generado por scripts/build-install.sh: NO editar a mano."
  echo "-- Pegar entero en Supabase > SQL Editor y pulsar Run, UNA SOLA VEZ en un"
  echo "-- proyecto vacio. Se ejecuta en una transaccion: o se instala todo o nada."
  echo "-- ========================================================================="
  echo "begin;"
  for m in supabase/migrations/*.sql; do
    echo
    echo "-- >>>>> $(basename "$m")"
    cat "$m"
  done
  echo
  echo "commit;"
} > "$out"
echo "Generado $out"

# Actualizaciones para un Supabase que ya tiene instaladas las anteriores (desde la 005).
for m in supabase/migrations/*.sql; do
  num=$(basename "$m" | sed -E 's/^[0-9]{8}([0-9]{6})_.*/\1/' | sed -E 's/^0*//')
  [ "$num" -ge 5 ] || continue
  name=$(basename "$m" .sql | sed -E 's/^[0-9]{14}_//')
  up=$(printf "supabase/instalar/actualizar_%03d_%s.sql" "$num" "$name")
  {
    echo "-- ========================================================================="
    echo "-- CLEARVENDOR - ACTUALIZACION $(printf %03d "$num"): $name"
    echo "-- Fichero generado por scripts/build-install.sh: NO editar a mano."
    echo "-- Pegar entero en Supabase > SQL Editor y pulsar Run, UNA SOLA VEZ, en un"
    echo "-- proyecto que ya tiene instaladas las actualizaciones anteriores."
    echo "-- Se ejecuta en una transaccion: o se aplica todo o nada."
    echo "-- ========================================================================="
    echo "begin;"
    echo
    cat "$m"
    echo
    echo "commit;"
  } > "$up"
  echo "Generado $up"
done
