#!/usr/bin/env bash
# Une todas las migraciones en un solo fichero para pegarlo en Supabase > SQL Editor.
# CI comprueba que esta al dia: si cambias una migracion, ejecuta este script.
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
