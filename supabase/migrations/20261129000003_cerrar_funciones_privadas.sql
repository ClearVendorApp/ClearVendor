-- =========================================================================
-- CLEARVENDOR - MIGRACION 003: cerrar las funciones internas
--
-- Las funciones de trigger del esquema private se crearon despues del
-- "revoke" de la 001 y quedaron ejecutables por PUBLIC. No se pueden llamar
-- fuera de un trigger, pero por higiene se cierran todas y se vuelven a
-- abrir solo las que usan las politicas de seguridad.
-- (Los triggers siguen funcionando: el permiso solo se comprueba al crearlos.)
-- =========================================================================

revoke all on all functions in schema private from public, anon, authenticated;

grant execute on function private.orgs_with(text), private.has_cap(uuid, text),
  private.my_supplier_ids(), private.is_supplier_user(uuid), private.try_uuid(text),
  private.role_allows(public.membership_role, text), private.norm_tax_id(text)
  to authenticated;

-- Funciones que se creen en el futuro en private: cerradas por defecto.
alter default privileges in schema private revoke execute on functions from public;
