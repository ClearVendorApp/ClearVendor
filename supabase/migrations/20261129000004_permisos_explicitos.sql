-- =========================================================================
-- CLEARVENDOR - MIGRACION 004: permisos de tabla explicitos
--
-- Los proyectos nuevos de Supabase ya no dan permisos automaticos sobre las
-- tablas de "public" a los roles de la API (anon / authenticated). La 001
-- daba por hecho que si y solo QUITABA permisos, asi que en un proyecto nuevo
-- los usuarios no podian ni leer sus propias tablas.
--
-- Aqui se fijan los permisos exactos, igual en proyectos antiguos y nuevos:
-- primero se quita todo y despues se da solo lo que el diseno necesita. Lo
-- que cada usuario ve de verdad lo siguen decidiendo las politicas (RLS).
-- Se puede ejecutar mas de una vez sin problema.
-- =========================================================================

grant usage on schema public to authenticated, service_role;

revoke all on all tables in schema public from anon, authenticated;

-- Solo lectura (los cambios van por funciones RPC con validacion)
grant select on public.organization_members, public.member_invitations, public.partner_relationships,
  public.document_versions, public.document_reviews, public.supplier_invitations,
  public.activity_logs, public.subscriptions
  to authenticated;

-- Organizaciones: leer y editar solo datos basicos (nunca is_partner ni status)
grant select on public.organizations to authenticated;
grant update (name, slug, tax_id, country_code, language_code, timezone) on public.organizations to authenticated;

-- Datos de trabajo: leer, crear y editar segun las politicas
grant select, insert, update on public.sites, public.suppliers, public.supplier_contacts,
  public.document_types, public.document_requirements, public.documents
  to authenticated;
grant select, insert, delete on public.supplier_sites to authenticated;
grant select, update on public.supplier_users to authenticated;
grant select, insert on public.site_documents, public.site_document_acks to authenticated;

-- Avisos: leer y marcar como leidos
grant select on public.notifications to authenticated;
grant update (read_at) on public.notifications to authenticated;

-- Vistas de cumplimiento
grant select on public.documents_overview, public.supplier_site_compliance to authenticated;

-- workers (fase 2) y stripe_events: sin acceso para usuarios.

-- service_role (procesos internos: webhooks de Stripe, avisos) ignora RLS.
grant all on all tables in schema public to service_role;
