-- =========================================================================
-- CLEARVENDOR - INSTALACION COMPLETA DE LA BASE DE DATOS
-- Fichero generado por scripts/build-install.sh: NO editar a mano.
-- Pegar entero en Supabase > SQL Editor y pulsar Run, UNA SOLA VEZ en un
-- proyecto vacio. Se ejecuta en una transaccion: o se instala todo o nada.
-- =========================================================================
begin;

-- >>>>> 20261129000001_init_v1_1.sql
-- =========================================================================
-- CLEARVENDOR - MIGRACION INICIAL REVISADA
-- Supabase / PostgreSQL 15+
-- Version 1.1 (revisa la 1.0)
--
-- Cambios principales respecto a la 1.0:
--   * Sin INSERT/UPDATE directos en organizaciones, miembros y relaciones
--     partner: todo pasa por funciones RPC que validan quien puede hacer que.
--   * El partner NUNCA puede crear, activar ni ampliar sus permisos: solo un
--     owner/admin de la empresa cliente los concede o revoca.
--   * Autorizacion por capacidad (read, manage, suppliers, review, reports,
--     admin, member), considerando el rol del usuario tambien dentro del partner.
--   * Helpers SECURITY DEFINER en el esquema "private" (no expuesto por la API).
--   * FKs compuestas (organization_id, x_id) para impedir mezclar datos de
--     organizaciones distintas.
--   * Acceso de contratistas (supplier_users) e invitaciones con token hasheado.
--   * Revision documental solo con permiso de revision; organization_id inmutable.
--   * Auditoria por triggers en la base de datos (no depende de n8n).
--   * Politicas de Storage por ruta org_id/supplier_id/document_id/archivo.
--   * Documentos del centro + acuses de recibo (RD 171/2004 arts. 7-8).
--   * Tabla workers creada pero cerrada (fase 2).
--
-- Pendiente conscientemente (siguiente migracion):
--   * Limitar al "responsable de centro" a sus centros (member_site_scopes).
--   * Plantillas de requisitos por actividad/centro y generacion automatica.
--
-- Probar SIEMPRE en clearvendor-dev con usuarios reales de Supabase antes de
-- subir documentacion real. Las politicas de Storage solo pueden probarse
-- en Supabase.
-- =========================================================================

create extension if not exists pgcrypto with schema extensions;

create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to authenticated;

-- -------------------------------------------------------------------------
-- 1. ENUMS
-- -------------------------------------------------------------------------

create type public.membership_role as enum ('owner','admin','manager','reviewer','viewer');
create type public.record_status as enum ('active','inactive','archived');
create type public.relationship_status as enum ('pending','active','revoked','rejected');
create type public.document_status as enum ('received','in_review','accepted','rejected');
-- "expired" ya no es un estado guardado: la vigencia se calcula (vista documents_overview).
create type public.requirement_status as enum ('pending','received','completed','rejected');
create type public.invitation_status as enum ('pending','accepted','expired','revoked');

-- -------------------------------------------------------------------------
-- 2. ORGANIZACIONES Y MIEMBROS
-- -------------------------------------------------------------------------

create table public.organizations (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) > 0),
  slug text unique,
  tax_id text,
  country_code char(2) not null default 'ES',
  language_code text not null default 'es',
  timezone text not null default 'Europe/Madrid',
  -- Una organizacion puede ser empresa directa y partner a la vez.
  is_partner boolean not null default false,
  status public.record_status not null default 'active',
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index idx_organizations_tax_id on public.organizations(tax_id);

create table public.organization_members (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role public.membership_role not null default 'viewer',
  status public.record_status not null default 'active',
  created_at timestamptz not null default now(),
  unique (organization_id, user_id)
);
create index idx_org_members_user on public.organization_members(user_id, status);

-- Invitaciones de usuarios a una organizacion (equipo interno).
create table public.member_invitations (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  email text not null,
  role public.membership_role not null default 'viewer',
  token_hash text not null unique,
  status public.invitation_status not null default 'pending',
  expires_at timestamptz not null default now() + interval '7 days',
  accepted_by uuid references auth.users(id),
  accepted_at timestamptz,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);
create index idx_member_inv_org on public.member_invitations(organization_id);

-- -------------------------------------------------------------------------
-- 3. RELACIONES PARTNER - CLIENTE
-- -------------------------------------------------------------------------

create table public.partner_relationships (
  id uuid primary key default gen_random_uuid(),
  partner_org_id uuid not null references public.organizations(id) on delete cascade,
  client_org_id uuid not null references public.organizations(id) on delete cascade,
  status public.relationship_status not null default 'pending',

  -- Permisos concedidos por el cliente (los unicos que cuentan).
  can_view_documents boolean not null default false,
  can_review_documents boolean not null default false,
  can_manage_documents boolean not null default false,
  can_manage_suppliers boolean not null default false,
  can_view_reports boolean not null default false,

  -- Permisos que el partner solicita (informativos, no dan acceso).
  requested_permissions jsonb not null default '{}'::jsonb,

  requested_by uuid references auth.users(id),
  requested_at timestamptz not null default now(),
  approved_by uuid references auth.users(id),
  approved_at timestamptz,
  revoked_by uuid references auth.users(id),
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  constraint partner_not_self check (partner_org_id <> client_org_id),
  -- Cualquier permiso de escritura implica lectura.
  constraint partner_write_implies_read check (
    can_view_documents or not (can_review_documents or can_manage_documents or can_manage_suppliers)
  ),
  -- Fuera de "active" no hay permisos.
  constraint partner_no_perms_unless_active check (
    status = 'active' or not (can_view_documents or can_review_documents
      or can_manage_documents or can_manage_suppliers or can_view_reports)
  ),
  unique (partner_org_id, client_org_id)
);
create index idx_partner_client on public.partner_relationships(client_org_id, status);
create index idx_partner_partner on public.partner_relationships(partner_org_id, status);

-- -------------------------------------------------------------------------
-- 4. CENTROS, CONTRATISTAS, CONTACTOS
-- -------------------------------------------------------------------------

create table public.sites (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  name text not null,
  address text,
  city text,
  postal_code text,
  country_code char(2) not null default 'ES',
  responsible_name text,
  responsible_email text,
  notes text,
  status public.record_status not null default 'active',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (organization_id, id)
);

create table public.suppliers (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  -- Subcontratista de primer nivel (la gestion multinivel queda fuera del MVP).
  parent_supplier_id uuid,
  name text not null,
  tax_id text,
  country_code char(2) not null default 'ES',
  address text,
  email text,
  phone text,
  activity_description text,
  status public.record_status not null default 'active',
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (organization_id, id),
  unique (organization_id, tax_id),
  foreign key (organization_id, parent_supplier_id)
    references public.suppliers(organization_id, id) on delete set null (parent_supplier_id),
  check (parent_supplier_id is null or parent_supplier_id <> id)
);

-- Contratista <-> centro de trabajo.
create table public.supplier_sites (
  organization_id uuid not null,
  supplier_id uuid not null,
  site_id uuid not null,
  created_at timestamptz not null default now(),
  primary key (supplier_id, site_id),
  foreign key (organization_id, supplier_id) references public.suppliers(organization_id, id) on delete cascade,
  foreign key (organization_id, site_id) references public.sites(organization_id, id) on delete cascade
);
create index idx_supplier_sites_org on public.supplier_sites(organization_id);

create table public.supplier_contacts (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  supplier_id uuid not null,
  name text not null,
  email text not null,
  phone text,
  is_primary boolean not null default false,
  created_at timestamptz not null default now(),
  foreign key (organization_id, supplier_id) references public.suppliers(organization_id, id) on delete cascade
);
create index idx_supplier_contacts_supplier on public.supplier_contacts(organization_id, supplier_id);

-- Usuarios del portal de contratistas (un mismo usuario puede atender a varios clientes).
create table public.supplier_users (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  supplier_id uuid not null,
  user_id uuid not null references auth.users(id) on delete cascade,
  status public.record_status not null default 'active',
  created_at timestamptz not null default now(),
  unique (supplier_id, user_id),
  foreign key (organization_id, supplier_id) references public.suppliers(organization_id, id) on delete cascade
);
create index idx_supplier_users_user on public.supplier_users(user_id, status);

-- Fase 2: trabajadores. Se crea ya para no romper el modelo; sin politicas = cerrada.
create table public.workers (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  supplier_id uuid not null,
  full_name text not null,
  status public.record_status not null default 'active',
  created_at timestamptz not null default now(),
  unique (organization_id, id),
  foreign key (organization_id, supplier_id) references public.suppliers(organization_id, id) on delete cascade
);

-- -------------------------------------------------------------------------
-- 5. TIPOS DOCUMENTALES Y REQUISITOS
-- -------------------------------------------------------------------------

create table public.document_types (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid references public.organizations(id) on delete cascade,
  country_code char(2) not null default 'ES',
  name text not null,
  description text,
  applies_to text not null default 'company' check (applies_to in ('company','worker','site')),
  -- Validez por defecto en meses (p. ej. 1 para RNT, 12 para certificados). Null = sin caducidad.
  default_validity_months integer check (default_validity_months > 0),
  is_global boolean not null default false,
  created_at timestamptz not null default now(),
  constraint document_type_scope check (
    (is_global and organization_id is null) or (not is_global and organization_id is not null)
  )
);
create index idx_document_types_org on public.document_types(organization_id);

create table public.document_requirements (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  supplier_id uuid not null,
  site_id uuid,
  document_type_id uuid not null references public.document_types(id),
  description text,
  is_mandatory boolean not null default true,
  status public.requirement_status not null default 'pending',
  due_date date,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (organization_id, id),
  foreign key (organization_id, supplier_id) references public.suppliers(organization_id, id) on delete cascade,
  foreign key (organization_id, site_id) references public.sites(organization_id, id) on delete set null (site_id)
);
create index idx_requirements_supplier on public.document_requirements(organization_id, supplier_id);

-- -------------------------------------------------------------------------
-- 6. DOCUMENTOS, VERSIONES, REVISIONES
-- -------------------------------------------------------------------------

create table public.documents (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  supplier_id uuid not null,
  requirement_id uuid,
  worker_id uuid,           -- fase 2
  document_type_id uuid not null references public.document_types(id),

  file_name text not null,
  storage_path text not null unique,
  mime_type text,
  file_size_bytes bigint check (file_size_bytes >= 0),

  issue_date date,
  expiry_date date,
  check (expiry_date is null or issue_date is null or expiry_date >= issue_date),

  status public.document_status not null default 'received',
  current_version integer not null default 1,

  uploaded_by uuid references auth.users(id),
  uploaded_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  unique (organization_id, id),
  foreign key (organization_id, supplier_id) references public.suppliers(organization_id, id) on delete cascade,
  foreign key (organization_id, requirement_id) references public.document_requirements(organization_id, id) on delete set null (requirement_id),
  foreign key (organization_id, worker_id) references public.workers(organization_id, id) on delete set null (worker_id),
  -- La ruta en Storage debe empezar por org/supplier/document.
  check (storage_path like organization_id::text || '/' || supplier_id::text || '/' || id::text || '/%')
);
create index idx_documents_supplier on public.documents(organization_id, supplier_id);
create index idx_documents_org_expiry on public.documents(organization_id, expiry_date);
create index idx_documents_org_status on public.documents(organization_id, status);

create table public.document_versions (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  document_id uuid not null,
  version_number integer not null,
  storage_path text not null,
  file_name text not null,
  uploaded_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  unique (document_id, version_number),
  foreign key (organization_id, document_id) references public.documents(organization_id, id) on delete cascade
);

create table public.document_reviews (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  document_id uuid not null,
  reviewer_id uuid references auth.users(id),
  -- Organizacion desde la que actua el revisor (la propia o el partner).
  reviewer_org_id uuid references public.organizations(id),
  decision text not null check (decision in ('accepted','rejected','request_changes')),
  comments text,
  created_at timestamptz not null default now(),
  foreign key (organization_id, document_id) references public.documents(organization_id, id) on delete cascade
);
create index idx_reviews_document on public.document_reviews(organization_id, document_id);

-- -------------------------------------------------------------------------
-- 7. INFORMACION DEL CENTRO AL CONTRATISTA (RD 171/2004 arts. 7-8)
-- -------------------------------------------------------------------------

create table public.site_documents (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  site_id uuid,             -- null = aplica a todos los centros
  title text not null,
  kind text not null default 'risk_info' check (kind in ('risk_info','emergency','instructions','other')),
  storage_path text not null unique,
  version_label text,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  unique (organization_id, id),
  foreign key (organization_id) references public.organizations(id) on delete cascade,
  foreign key (organization_id, site_id) references public.sites(organization_id, id) on delete cascade
);

create table public.site_document_acks (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  site_document_id uuid not null,
  supplier_id uuid not null,
  acknowledged_by uuid not null references auth.users(id) default auth.uid(),
  acknowledged_at timestamptz not null default now(),
  unique (site_document_id, supplier_id),
  foreign key (organization_id, site_document_id) references public.site_documents(organization_id, id) on delete cascade,
  foreign key (organization_id, supplier_id) references public.suppliers(organization_id, id) on delete cascade
);

-- -------------------------------------------------------------------------
-- 8. INVITACIONES DE CONTRATISTAS, NOTIFICACIONES, HISTORIAL, SUSCRIPCIONES
-- -------------------------------------------------------------------------

create table public.supplier_invitations (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  supplier_id uuid not null,
  email text not null,
  token_hash text not null unique,
  status public.invitation_status not null default 'pending',
  expires_at timestamptz not null default now() + interval '14 days',
  accepted_by uuid references auth.users(id),
  accepted_at timestamptz,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  foreign key (organization_id, supplier_id) references public.suppliers(organization_id, id) on delete cascade
);
create index idx_supplier_inv_org on public.supplier_invitations(organization_id, supplier_id);

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  recipient_user_id uuid references auth.users(id),
  recipient_email text,
  notification_type text not null,
  -- Clave de idempotencia para n8n, p. ej. 'expiry:30:<document_id>'.
  dedupe_key text unique,
  subject text,
  message text,
  status text not null default 'pending' check (status in ('pending','sent','failed','skipped')),
  sent_at timestamptz,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index idx_notifications_recipient on public.notifications(recipient_user_id, created_at desc);

create table public.activity_logs (
  id bigint generated always as identity primary key,
  organization_id uuid not null references public.organizations(id) on delete cascade,
  user_id uuid,
  action text not null,
  entity_type text not null,
  entity_id uuid,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index idx_activity_logs_org_date on public.activity_logs(organization_id, created_at desc);

create table public.subscriptions (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null unique references public.organizations(id) on delete cascade,
  -- Organizacion que paga (puede ser el partner que gestiona al cliente).
  billing_org_id uuid references public.organizations(id),
  plan_code text not null default 'trial',
  stripe_customer_id text,
  stripe_subscription_id text unique,
  status text not null default 'trialing',
  current_period_start timestamptz,
  current_period_end timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Idempotencia de webhooks de Stripe (solo service_role).
create table public.stripe_events (
  id text primary key,
  type text not null,
  processed_at timestamptz not null default now(),
  payload jsonb
);

-- -------------------------------------------------------------------------
-- 9. FUNCIONES DE AUTORIZACION (esquema private, SECURITY DEFINER)
-- -------------------------------------------------------------------------
-- Capacidades:
--   member    -> miembro directo, cualquier rol (miembros, suscripcion)
--   admin     -> miembro directo owner/admin (ajustes, equipo, partners)
--   read      -> leer centros, contratistas, requisitos, documentos
--   manage    -> crear/editar requisitos, documentos e invitaciones de contratistas
--   suppliers -> crear/editar centros, contratistas y contactos
--   review    -> aceptar/rechazar documentos
--   reports   -> informes e historial
-- Miembro directo: read/reports cualquier rol; manage/suppliers owner/admin/manager;
-- review owner/admin/manager/reviewer.
-- Partner: misma regla de rol DENTRO de su organizacion partner y, ademas, el
-- permiso correspondiente de una relacion activa. Nunca member/admin.

create or replace function private.role_allows(r public.membership_role, cap text)
returns boolean language sql immutable set search_path = '' as $$
  select case cap
    when 'member'    then true
    when 'read'      then true
    when 'reports'   then true
    when 'admin'     then r in ('owner','admin')
    when 'manage'    then r in ('owner','admin','manager')
    when 'suppliers' then r in ('owner','admin','manager')
    when 'review'    then r in ('owner','admin','manager','reviewer')
    else false end;
$$;

-- Conjunto de organizaciones en las que el usuario actual tiene la capacidad.
-- Usado como "organization_id in (select private.orgs_with('read'))", que
-- Postgres evalua una sola vez por consulta.
create or replace function private.orgs_with(cap text)
returns setof uuid language sql stable security definer set search_path = '' as $$
  select m.organization_id
  from public.organization_members m
  join public.organizations o on o.id = m.organization_id and o.status = 'active'
  where m.user_id = (select auth.uid())
    and m.status = 'active'
    and private.role_allows(m.role, cap)
  union
  select pr.client_org_id
  from public.partner_relationships pr
  join public.organizations po on po.id = pr.partner_org_id and po.status = 'active' and po.is_partner
  join public.organization_members pm
    on pm.organization_id = pr.partner_org_id
   and pm.user_id = (select auth.uid())
   and pm.status = 'active'
  where pr.status = 'active'
    and cap in ('read','manage','suppliers','review','reports')
    and private.role_allows(pm.role, cap)
    and case cap
          when 'read'      then pr.can_view_documents
          when 'manage'    then pr.can_manage_documents
          when 'suppliers' then pr.can_manage_suppliers
          when 'review'    then pr.can_review_documents
          when 'reports'   then pr.can_view_reports
        end;
$$;

create or replace function private.has_cap(org uuid, cap text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.orgs_with(cap) x where x = org);
$$;

-- Contratistas a los que el usuario actual tiene acceso como usuario del portal.
create or replace function private.my_supplier_ids()
returns setof uuid language sql stable security definer set search_path = '' as $$
  select su.supplier_id
  from public.supplier_users su
  join public.suppliers s on s.id = su.supplier_id and s.status = 'active'
  where su.user_id = (select auth.uid()) and su.status = 'active';
$$;

create or replace function private.is_supplier_user(sup uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.my_supplier_ids() x where x = sup);
$$;

create or replace function private.try_uuid(t text)
returns uuid language plpgsql immutable set search_path = '' as $$
begin
  return t::uuid;
exception when others then
  return null;
end;
$$;

create or replace function private.hash_token(t text)
returns text language sql immutable set search_path = '' as $$
  select encode(extensions.digest(convert_to(t, 'UTF8'), 'sha256'), 'hex');
$$;

create or replace function private.new_token()
returns text language sql volatile set search_path = '' as $$
  select encode(extensions.gen_random_bytes(32), 'hex');
$$;

create or replace function private.log(org uuid, act text, etype text, eid uuid, meta jsonb default '{}'::jsonb)
returns void language sql security definer set search_path = '' as $$
  insert into public.activity_logs(organization_id, user_id, action, entity_type, entity_id, metadata)
  values (org, (select auth.uid()), act, etype, eid, coalesce(meta, '{}'::jsonb));
$$;

revoke all on all functions in schema private from public, anon;
grant execute on function private.orgs_with(text), private.has_cap(uuid, text),
  private.my_supplier_ids(), private.is_supplier_user(uuid), private.try_uuid(text),
  private.role_allows(public.membership_role, text)
  to authenticated;

-- -------------------------------------------------------------------------
-- 10. TRIGGERS: updated_at, organization_id inmutable, ultimo owner, revision
-- -------------------------------------------------------------------------

create or replace function private.set_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin new.updated_at = now(); return new; end; $$;

create or replace function private.lock_tenant()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.organization_id is distinct from old.organization_id then
    raise exception 'organization_id no puede cambiarse' using errcode = '42501';
  end if;
  return new;
end; $$;

do $$
declare t text;
begin
  foreach t in array array['organizations','sites','suppliers','document_requirements','documents',
                           'partner_relationships','subscriptions'] loop
    execute format('create trigger %I_updated_at before update on public.%I
                    for each row execute function private.set_updated_at()', t, t);
  end loop;
  foreach t in array array['organization_members','sites','suppliers','supplier_contacts','supplier_users',
                           'supplier_sites','document_requirements','documents','document_versions',
                           'document_reviews','site_documents','site_document_acks','supplier_invitations',
                           'member_invitations','notifications','workers'] loop
    execute format('create trigger %I_lock_tenant before update on public.%I
                    for each row execute function private.lock_tenant()', t, t);
  end loop;
end $$;

-- Una organizacion nunca puede quedarse sin owner activo.
create or replace function private.keep_last_owner()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if old.role = 'owner' and old.status = 'active'
     and (tg_op = 'DELETE' or new.role <> 'owner' or new.status <> 'active')
     and not exists (select 1 from public.organization_members m
                     where m.organization_id = old.organization_id and m.id <> old.id
                       and m.role = 'owner' and m.status = 'active')
     and exists (select 1 from public.organizations o where o.id = old.organization_id) then
    raise exception 'La organizacion debe conservar al menos un owner activo' using errcode = '42501';
  end if;
  return coalesce(new, old);
end; $$;
create trigger organization_members_last_owner
before update or delete on public.organization_members
for each row execute function private.keep_last_owner();

-- Cambios de estado de documentos: solo con capacidad de revision y transiciones validas.
create or replace function private.guard_document_update()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.supplier_id is distinct from old.supplier_id
     or new.storage_path is distinct from old.storage_path
     or new.uploaded_by is distinct from old.uploaded_by then
    raise exception 'Campos inmutables del documento' using errcode = '42501';
  end if;
  if new.status is distinct from old.status then
    if (select auth.uid()) is not null and not private.has_cap(old.organization_id, 'review') then
      raise exception 'Sin permiso de revision' using errcode = '42501';
    end if;
    if not (old.status, new.status) in (('received','in_review'),('received','accepted'),('received','rejected'),
                                        ('in_review','accepted'),('in_review','rejected'),
                                        ('accepted','rejected'),('rejected','received')) then
      raise exception 'Transicion no permitida: % -> %', old.status, new.status;
    end if;
  end if;
  return new;
end; $$;
create trigger documents_guard before update on public.documents
for each row execute function private.guard_document_update();

-- El requisito pasa a "received" cuando llega un documento.
create or replace function private.on_document_insert()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.requirement_id is not null then
    update public.document_requirements set status = 'received'
    where id = new.requirement_id and status in ('pending','rejected');
  end if;
  insert into public.document_versions(organization_id, document_id, version_number, storage_path, file_name, uploaded_by)
  values (new.organization_id, new.id, 1, new.storage_path, new.file_name, new.uploaded_by);
  perform private.log(new.organization_id, 'document.uploaded', 'document', new.id,
                      jsonb_build_object('supplier_id', new.supplier_id, 'requirement_id', new.requirement_id));
  return new;
end; $$;
create trigger documents_after_insert after insert on public.documents
for each row execute function private.on_document_insert();

-- -------------------------------------------------------------------------
-- 11. AUDITORIA AUTOMATICA
-- -------------------------------------------------------------------------

create or replace function private.audit_row()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  r jsonb := to_jsonb(coalesce(new, old));
  org uuid;
begin
  org := coalesce((r->>'client_org_id')::uuid, (r->>'organization_id')::uuid);
  -- Borrado en cascada de una organizacion: no hay donde registrar.
  if not exists (select 1 from public.organizations o where o.id = org) then
    return coalesce(new, old);
  end if;
  perform private.log(org, lower(tg_table_name || '.' || tg_op), tg_table_name, (r->>'id')::uuid,
    case when tg_op = 'UPDATE' then jsonb_build_object('old', to_jsonb(old), 'new', to_jsonb(new))
         else jsonb_build_object('row', r) end);
  return coalesce(new, old);
end; $$;

create trigger audit_partner_relationships after insert or update or delete on public.partner_relationships
for each row execute function private.audit_row();
create trigger audit_organization_members after insert or update or delete on public.organization_members
for each row execute function private.audit_row();
create trigger audit_suppliers after insert or update or delete on public.suppliers
for each row execute function private.audit_row();
create trigger audit_document_reviews after insert on public.document_reviews
for each row execute function private.audit_row();
create trigger audit_supplier_users after insert or update or delete on public.supplier_users
for each row execute function private.audit_row();

-- -------------------------------------------------------------------------
-- 12. FUNCIONES RPC (lo que llama WeWeb)
-- -------------------------------------------------------------------------

-- 12.1 Alta de organizacion: crea organizacion + owner + suscripcion de prueba.
create or replace function public.create_organization(
  p_name text, p_country_code char(2) default 'ES', p_tax_id text default null, p_is_partner boolean default false)
returns uuid language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); org uuid;
begin
  if uid is null then raise exception 'No autenticado' using errcode = '42501'; end if;
  insert into public.organizations(name, country_code, tax_id, is_partner, created_by)
  values (p_name, coalesce(p_country_code, 'ES'), p_tax_id, coalesce(p_is_partner, false), uid)
  returning id into org;
  insert into public.organization_members(organization_id, user_id, role) values (org, uid, 'owner');
  insert into public.subscriptions(organization_id, billing_org_id) values (org, org);
  return org;
end; $$;

-- 12.2 Equipo: invitar, aceptar, cambiar rol.
create or replace function public.invite_member(p_org uuid, p_email text, p_role public.membership_role default 'viewer')
returns table (invitation_id uuid, token text)
language plpgsql security definer set search_path = '' as $$
declare t text := private.new_token(); my_role public.membership_role;
begin
  if not private.has_cap(p_org, 'admin') then raise exception 'Sin permiso' using errcode = '42501'; end if;
  select role into my_role from public.organization_members
  where organization_id = p_org and user_id = auth.uid() and status = 'active';
  if p_role = 'owner' and my_role <> 'owner' then
    raise exception 'Solo un owner puede invitar a otro owner' using errcode = '42501';
  end if;
  insert into public.member_invitations(organization_id, email, role, token_hash, created_by)
  values (p_org, lower(trim(p_email)), p_role, private.hash_token(t), auth.uid())
  returning id into invitation_id;
  token := t;
  return next;
end; $$;

create or replace function public.accept_member_invitation(p_token text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare inv public.member_invitations; uid uuid := auth.uid();
begin
  if uid is null then raise exception 'No autenticado' using errcode = '42501'; end if;
  select * into inv from public.member_invitations
  where token_hash = private.hash_token(p_token) for update;
  if inv.id is null or inv.status <> 'pending' or inv.expires_at < now() then
    raise exception 'Invitacion no valida o caducada';
  end if;
  if lower(coalesce(auth.jwt()->>'email', '')) <> inv.email then
    raise exception 'La invitacion pertenece a otro email' using errcode = '42501';
  end if;
  insert into public.organization_members(organization_id, user_id, role)
  values (inv.organization_id, uid, inv.role)
  on conflict (organization_id, user_id) do update set role = excluded.role, status = 'active';
  update public.member_invitations set status = 'accepted', accepted_by = uid, accepted_at = now() where id = inv.id;
  return inv.organization_id;
end; $$;

create or replace function public.set_member_role(p_org uuid, p_user uuid,
  p_role public.membership_role, p_status public.record_status default 'active')
returns void language plpgsql security definer set search_path = '' as $$
declare my_role public.membership_role; target_role public.membership_role;
begin
  if not private.has_cap(p_org, 'admin') then raise exception 'Sin permiso' using errcode = '42501'; end if;
  if p_user = auth.uid() then raise exception 'No puedes cambiar tu propio rol' using errcode = '42501'; end if;
  select role into my_role from public.organization_members where organization_id = p_org and user_id = auth.uid();
  select role into target_role from public.organization_members where organization_id = p_org and user_id = p_user;
  if target_role is null then raise exception 'El usuario no es miembro'; end if;
  if my_role <> 'owner' and (target_role = 'owner' or p_role = 'owner') then
    raise exception 'Solo un owner puede gestionar owners' using errcode = '42501';
  end if;
  update public.organization_members set role = p_role, status = p_status
  where organization_id = p_org and user_id = p_user;
end; $$;

-- 12.3 Partners.
-- El partner solicita acceso a un cliente ya existente (identificado por CIF).
-- Se crea en "pending" y SIN permisos; solo guarda lo que solicita.
create or replace function public.request_client_access(p_partner_org uuid, p_client_tax_id text,
  p_requested jsonb default '{"can_view_documents":true}'::jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare client uuid; rel uuid;
begin
  if not private.has_cap(p_partner_org, 'admin') then raise exception 'Sin permiso' using errcode = '42501'; end if;
  if not exists (select 1 from public.organizations where id = p_partner_org and is_partner) then
    raise exception 'La organizacion no esta dada de alta como partner';
  end if;
  select id into client from public.organizations where tax_id = p_client_tax_id and status = 'active';
  -- Devuelve null si no existe o si ya hay una relacion activa/pendiente.
  if client is null then return null; end if;
  insert into public.partner_relationships(partner_org_id, client_org_id, status, requested_permissions, requested_by)
  values (p_partner_org, client, 'pending', coalesce(p_requested, '{}'::jsonb), auth.uid())
  on conflict (partner_org_id, client_org_id) do update
    set status = 'pending', requested_permissions = excluded.requested_permissions,
        requested_by = excluded.requested_by, requested_at = now()
    where public.partner_relationships.status in ('rejected','revoked')
  returning id into rel;
  return rel;
end; $$;

-- El partner da de alta el espacio de un cliente nuevo. El partner NO obtiene
-- acceso hasta que el owner invitado acepte y conceda permisos.
create or replace function public.create_client_workspace(p_partner_org uuid, p_name text, p_tax_id text,
  p_owner_email text, p_requested jsonb default '{"can_view_documents":true,"can_review_documents":true}'::jsonb)
returns table (client_org_id uuid, owner_invitation_token text)
language plpgsql security definer set search_path = '' as $$
declare t text := private.new_token();
begin
  if not private.has_cap(p_partner_org, 'admin') then raise exception 'Sin permiso' using errcode = '42501'; end if;
  if not exists (select 1 from public.organizations where id = p_partner_org and is_partner) then
    raise exception 'La organizacion no esta dada de alta como partner';
  end if;
  insert into public.organizations(name, tax_id, created_by) values (p_name, p_tax_id, auth.uid())
  returning id into client_org_id;
  insert into public.subscriptions(organization_id, billing_org_id) values (client_org_id, p_partner_org);
  insert into public.member_invitations(organization_id, email, role, token_hash, created_by, expires_at)
  values (client_org_id, lower(trim(p_owner_email)), 'owner', private.hash_token(t), auth.uid(), now() + interval '30 days');
  insert into public.partner_relationships(partner_org_id, client_org_id, status, requested_permissions, requested_by)
  values (p_partner_org, client_org_id, 'pending', coalesce(p_requested, '{}'::jsonb), auth.uid());
  owner_invitation_token := t;
  return next;
end; $$;

-- El cliente (owner/admin) concede, ajusta o activa permisos. Es la UNICA via para dar acceso.
create or replace function public.set_partner_permissions(p_relationship uuid,
  p_view boolean, p_review boolean, p_manage_documents boolean, p_manage_suppliers boolean, p_reports boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare rel public.partner_relationships;
begin
  select * into rel from public.partner_relationships where id = p_relationship for update;
  if rel.id is null or not private.has_cap(rel.client_org_id, 'admin') then
    raise exception 'Sin permiso' using errcode = '42501';
  end if;
  update public.partner_relationships set
    status = 'active',
    can_view_documents   = coalesce(p_view,false) or coalesce(p_review,false) or coalesce(p_manage_documents,false) or coalesce(p_manage_suppliers,false),
    can_review_documents = coalesce(p_review,false),
    can_manage_documents = coalesce(p_manage_documents,false),
    can_manage_suppliers = coalesce(p_manage_suppliers,false),
    can_view_reports     = coalesce(p_reports,false),
    approved_by = auth.uid(), approved_at = now(), revoked_by = null, revoked_at = null
  where id = p_relationship;
end; $$;

-- El cliente rechaza una solicitud o revoca un acceso activo. El partner puede
-- renunciar (revocar) por su parte, pero nunca activar.
create or replace function public.revoke_partner(p_relationship uuid, p_reject boolean default false)
returns void language plpgsql security definer set search_path = '' as $$
declare rel public.partner_relationships;
begin
  select * into rel from public.partner_relationships where id = p_relationship for update;
  if rel.id is null or not (private.has_cap(rel.client_org_id, 'admin') or private.has_cap(rel.partner_org_id, 'admin')) then
    raise exception 'Sin permiso' using errcode = '42501';
  end if;
  update public.partner_relationships set
    status = case when p_reject and rel.status = 'pending' then 'rejected'::public.relationship_status
                  else 'revoked'::public.relationship_status end,
    can_view_documents = false, can_review_documents = false, can_manage_documents = false,
    can_manage_suppliers = false, can_view_reports = false,
    revoked_by = auth.uid(), revoked_at = now()
  where id = p_relationship;
end; $$;

-- 12.4 Contratistas: invitacion y aceptacion.
create or replace function public.invite_supplier_user(p_org uuid, p_supplier uuid, p_email text)
returns table (invitation_id uuid, token text)
language plpgsql security definer set search_path = '' as $$
declare t text := private.new_token();
begin
  if not private.has_cap(p_org, 'manage') then raise exception 'Sin permiso' using errcode = '42501'; end if;
  insert into public.supplier_invitations(organization_id, supplier_id, email, token_hash, created_by)
  values (p_org, p_supplier, lower(trim(p_email)), private.hash_token(t), auth.uid())
  returning id into invitation_id;
  perform private.log(p_org, 'supplier_invitation.created', 'supplier', p_supplier, jsonb_build_object('email', lower(trim(p_email))));
  token := t;
  return next;
end; $$;

create or replace function public.accept_supplier_invitation(p_token text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare inv public.supplier_invitations; uid uuid := auth.uid();
begin
  if uid is null then raise exception 'No autenticado' using errcode = '42501'; end if;
  select * into inv from public.supplier_invitations where token_hash = private.hash_token(p_token) for update;
  if inv.id is null or inv.status <> 'pending' or inv.expires_at < now() then
    raise exception 'Invitacion no valida o caducada';
  end if;
  if lower(coalesce(auth.jwt()->>'email', '')) <> inv.email then
    raise exception 'La invitacion pertenece a otro email' using errcode = '42501';
  end if;
  insert into public.supplier_users(organization_id, supplier_id, user_id)
  values (inv.organization_id, inv.supplier_id, uid)
  on conflict (supplier_id, user_id) do update set status = 'active';
  update public.supplier_invitations set status = 'accepted', accepted_by = uid, accepted_at = now() where id = inv.id;
  return inv.supplier_id;
end; $$;

-- 12.5 Revision documental.
create or replace function public.review_document(p_document uuid, p_decision text, p_comments text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare d public.documents; via uuid;
begin
  select * into d from public.documents where id = p_document for update;
  if d.id is null or not private.has_cap(d.organization_id, 'review') then
    raise exception 'Sin permiso de revision' using errcode = '42501';
  end if;
  if p_decision not in ('accepted','rejected','request_changes') then raise exception 'Decision no valida'; end if;
  if p_decision in ('rejected','request_changes') and coalesce(trim(p_comments), '') = '' then
    raise exception 'Un rechazo necesita comentario para el contratista';
  end if;
  -- Organizacion desde la que actua el revisor.
  select case when exists (select 1 from public.organization_members m where m.organization_id = d.organization_id
                           and m.user_id = auth.uid() and m.status = 'active')
              then d.organization_id
              else (select pr.partner_org_id from public.partner_relationships pr
                    join public.organization_members pm on pm.organization_id = pr.partner_org_id
                    where pr.client_org_id = d.organization_id and pr.status = 'active' and pr.can_review_documents
                      and pm.user_id = auth.uid() and pm.status = 'active' limit 1) end
  into via;
  update public.documents set status = case when p_decision = 'accepted' then 'accepted'::public.document_status
                                            else 'rejected'::public.document_status end
  where id = p_document;
  insert into public.document_reviews(organization_id, document_id, reviewer_id, reviewer_org_id, decision, comments)
  values (d.organization_id, d.id, auth.uid(), via, p_decision, p_comments);
  if d.requirement_id is not null then
    update public.document_requirements
    set status = case when p_decision = 'accepted' then 'completed'::public.requirement_status
                      else 'rejected'::public.requirement_status end
    where id = d.requirement_id;
  end if;
end; $$;

revoke all on function public.create_organization(text, char, text, boolean),
  public.invite_member(uuid, text, public.membership_role), public.accept_member_invitation(text),
  public.set_member_role(uuid, uuid, public.membership_role, public.record_status),
  public.request_client_access(uuid, text, jsonb), public.create_client_workspace(uuid, text, text, text, jsonb),
  public.set_partner_permissions(uuid, boolean, boolean, boolean, boolean, boolean),
  public.revoke_partner(uuid, boolean), public.invite_supplier_user(uuid, uuid, text),
  public.accept_supplier_invitation(text), public.review_document(uuid, text, text)
  from public, anon;
grant execute on function public.create_organization(text, char, text, boolean),
  public.invite_member(uuid, text, public.membership_role), public.accept_member_invitation(text),
  public.set_member_role(uuid, uuid, public.membership_role, public.record_status),
  public.request_client_access(uuid, text, jsonb), public.create_client_workspace(uuid, text, text, text, jsonb),
  public.set_partner_permissions(uuid, boolean, boolean, boolean, boolean, boolean),
  public.revoke_partner(uuid, boolean), public.invite_supplier_user(uuid, uuid, text),
  public.accept_supplier_invitation(text), public.review_document(uuid, text, text)
  to authenticated;

-- -------------------------------------------------------------------------
-- 13. ROW LEVEL SECURITY
-- -------------------------------------------------------------------------

do $$
declare t text;
begin
  foreach t in array array['organizations','organization_members','member_invitations','partner_relationships',
    'sites','suppliers','supplier_sites','supplier_contacts','supplier_users','workers','document_types',
    'document_requirements','documents','document_versions','document_reviews','site_documents',
    'site_document_acks','supplier_invitations','notifications','activity_logs','subscriptions','stripe_events'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
  end loop;
end $$;

-- Organizaciones: miembros directos y partners con lectura ven la ficha.
-- Altas solo por RPC. Edicion: owner/admin, y nunca de is_partner/status por la API.
create policy org_select on public.organizations for select to authenticated
using (id in (select private.orgs_with('read')));
create policy org_update on public.organizations for update to authenticated
using (id in (select private.orgs_with('admin')))
with check (id in (select private.orgs_with('admin')));
revoke update on public.organizations from authenticated;
grant update (name, slug, tax_id, country_code, language_code, timezone) on public.organizations to authenticated;
revoke insert, delete on public.organizations from authenticated;

-- Miembros: solo miembros directos ven el equipo. Cambios por RPC.
create policy members_select on public.organization_members for select to authenticated
using (organization_id in (select private.orgs_with('member')) or user_id = (select auth.uid()));
revoke insert, update, delete on public.organization_members from authenticated;

create policy member_inv_select on public.member_invitations for select to authenticated
using (organization_id in (select private.orgs_with('admin')));
revoke insert, update, delete on public.member_invitations from authenticated;

-- Relaciones partner: ambas partes las ven. Ningun cambio directo.
create policy partner_rel_select on public.partner_relationships for select to authenticated
using (partner_org_id in (select private.orgs_with('member'))
    or client_org_id in (select private.orgs_with('member')));
revoke insert, update, delete on public.partner_relationships from authenticated;

-- Centros
create policy sites_select on public.sites for select to authenticated
using (organization_id in (select private.orgs_with('read'))
    or id in (select ss.site_id from public.supplier_sites ss where ss.supplier_id in (select private.my_supplier_ids())));
create policy sites_insert on public.sites for insert to authenticated
with check (organization_id in (select private.orgs_with('suppliers')));
create policy sites_update on public.sites for update to authenticated
using (organization_id in (select private.orgs_with('suppliers')))
with check (organization_id in (select private.orgs_with('suppliers')));

-- Contratistas
create policy suppliers_select on public.suppliers for select to authenticated
using (organization_id in (select private.orgs_with('read')) or id in (select private.my_supplier_ids()));
create policy suppliers_insert on public.suppliers for insert to authenticated
with check (organization_id in (select private.orgs_with('suppliers')));
create policy suppliers_update on public.suppliers for update to authenticated
using (organization_id in (select private.orgs_with('suppliers')))
with check (organization_id in (select private.orgs_with('suppliers')));

create policy supplier_sites_select on public.supplier_sites for select to authenticated
using (organization_id in (select private.orgs_with('read')) or supplier_id in (select private.my_supplier_ids()));
create policy supplier_sites_insert on public.supplier_sites for insert to authenticated
with check (organization_id in (select private.orgs_with('suppliers')));
create policy supplier_sites_delete on public.supplier_sites for delete to authenticated
using (organization_id in (select private.orgs_with('suppliers')));

create policy supplier_contacts_select on public.supplier_contacts for select to authenticated
using (organization_id in (select private.orgs_with('read')) or supplier_id in (select private.my_supplier_ids()));
create policy supplier_contacts_insert on public.supplier_contacts for insert to authenticated
with check (organization_id in (select private.orgs_with('suppliers')));
create policy supplier_contacts_update on public.supplier_contacts for update to authenticated
using (organization_id in (select private.orgs_with('suppliers')))
with check (organization_id in (select private.orgs_with('suppliers')));

create policy supplier_users_select on public.supplier_users for select to authenticated
using (organization_id in (select private.orgs_with('read')) or user_id = (select auth.uid()));
create policy supplier_users_update on public.supplier_users for update to authenticated
using (organization_id in (select private.orgs_with('manage')))
with check (organization_id in (select private.orgs_with('manage')));
revoke insert, delete on public.supplier_users from authenticated;

-- workers: sin politicas hasta la fase 2 (acceso cerrado).

-- Tipos documentales: globales visibles para todos; propios por organizacion.
create policy doc_types_select on public.document_types for select to authenticated
using (is_global or organization_id in (select private.orgs_with('read'))
    or organization_id in (select s.organization_id from public.suppliers s where s.id in (select private.my_supplier_ids())));
create policy doc_types_insert on public.document_types for insert to authenticated
with check (not is_global and organization_id in (select private.orgs_with('manage')));
create policy doc_types_update on public.document_types for update to authenticated
using (not is_global and organization_id in (select private.orgs_with('manage')))
with check (not is_global and organization_id in (select private.orgs_with('manage')));

-- Requisitos
create policy requirements_select on public.document_requirements for select to authenticated
using (organization_id in (select private.orgs_with('read')) or supplier_id in (select private.my_supplier_ids()));
create policy requirements_insert on public.document_requirements for insert to authenticated
with check (organization_id in (select private.orgs_with('manage')));
create policy requirements_update on public.document_requirements for update to authenticated
using (organization_id in (select private.orgs_with('manage')))
with check (organization_id in (select private.orgs_with('manage')));

-- Documentos: el contratista sube a su propio contratista y siempre en "received".
create policy documents_select on public.documents for select to authenticated
using (organization_id in (select private.orgs_with('read')) or supplier_id in (select private.my_supplier_ids()));
create policy documents_insert on public.documents for insert to authenticated
with check (
  status = 'received' and uploaded_by = (select auth.uid())
  and (organization_id in (select private.orgs_with('manage')) or supplier_id in (select private.my_supplier_ids()))
);
create policy documents_update on public.documents for update to authenticated
using (organization_id in (select private.orgs_with('manage')) or organization_id in (select private.orgs_with('review')))
with check (organization_id in (select private.orgs_with('manage')) or organization_id in (select private.orgs_with('review')));
revoke delete on public.documents from authenticated;

create policy versions_select on public.document_versions for select to authenticated
using (organization_id in (select private.orgs_with('read'))
    or document_id in (select d.id from public.documents d where d.supplier_id in (select private.my_supplier_ids())));
revoke insert, update, delete on public.document_versions from authenticated;

create policy reviews_select on public.document_reviews for select to authenticated
using (organization_id in (select private.orgs_with('read'))
    or document_id in (select d.id from public.documents d where d.supplier_id in (select private.my_supplier_ids())));
revoke insert, update, delete on public.document_reviews from authenticated;

-- Documentos del centro y acuses
create policy site_docs_select on public.site_documents for select to authenticated
using (organization_id in (select private.orgs_with('read'))
    or organization_id in (select s.organization_id from public.suppliers s where s.id in (select private.my_supplier_ids())));
create policy site_docs_insert on public.site_documents for insert to authenticated
with check (organization_id in (select private.orgs_with('suppliers')));

create policy site_acks_select on public.site_document_acks for select to authenticated
using (organization_id in (select private.orgs_with('read')) or supplier_id in (select private.my_supplier_ids()));
create policy site_acks_insert on public.site_document_acks for insert to authenticated
with check (supplier_id in (select private.my_supplier_ids()) and acknowledged_by = (select auth.uid()));

-- Invitaciones de contratistas: solo lectura; altas por RPC.
create policy supplier_inv_select on public.supplier_invitations for select to authenticated
using (organization_id in (select private.orgs_with('manage')));
revoke insert, update, delete on public.supplier_invitations from authenticated;

-- Notificaciones: solo las propias.
create policy notifications_select on public.notifications for select to authenticated
using (recipient_user_id = (select auth.uid()));
create policy notifications_mark_read on public.notifications for update to authenticated
using (recipient_user_id = (select auth.uid()))
with check (recipient_user_id = (select auth.uid()));
revoke insert, delete on public.notifications from authenticated;
revoke update on public.notifications from authenticated;
grant update (read_at) on public.notifications to authenticated;

-- Historial: lectura con capacidad de informes. Escritura solo por triggers.
create policy logs_select on public.activity_logs for select to authenticated
using (organization_id in (select private.orgs_with('reports')));
revoke insert, update, delete on public.activity_logs from authenticated;

-- Suscripciones: solo miembros directos de la organizacion o de la que paga.
create policy subscriptions_select on public.subscriptions for select to authenticated
using (organization_id in (select private.orgs_with('member')) or billing_org_id in (select private.orgs_with('admin')));
revoke insert, update, delete on public.subscriptions from authenticated;

-- stripe_events: sin politicas (solo service_role desde el webhook).
revoke all on public.stripe_events from authenticated;

-- -------------------------------------------------------------------------
-- 14. VISTAS
-- -------------------------------------------------------------------------

-- Vigencia calculada (no se guarda). security_invoker = respeta RLS del usuario.
create view public.documents_overview with (security_invoker = true) as
select d.*,
  case
    when d.expiry_date is null then 'no_expiry'
    when d.expiry_date < current_date then 'expired'
    when d.expiry_date <= current_date + 30 then 'expiring_soon'
    else 'valid'
  end as validity
from public.documents d;

-- Estado de cada contratista por centro: apto si todos sus requisitos
-- obligatorios (del centro o generales) tienen un documento aceptado y vigente.
create view public.supplier_site_compliance with (security_invoker = true) as
select ss.organization_id, ss.supplier_id, ss.site_id,
  count(r.id) filter (where r.is_mandatory) as mandatory_requirements,
  count(r.id) filter (where r.is_mandatory and ok.id is null) as missing_or_invalid,
  (count(r.id) filter (where r.is_mandatory and ok.id is null) = 0) as is_compliant
from public.supplier_sites ss
left join public.document_requirements r
  on r.organization_id = ss.organization_id and r.supplier_id = ss.supplier_id
 and (r.site_id is null or r.site_id = ss.site_id)
left join lateral (
  select d.id from public.documents d
  where d.organization_id = r.organization_id and d.requirement_id = r.id and d.status = 'accepted'
    and (d.expiry_date is null or d.expiry_date >= current_date)
  limit 1) ok on true
group by ss.organization_id, ss.supplier_id, ss.site_id;

revoke all on public.documents_overview, public.supplier_site_compliance from anon;
grant select on public.documents_overview, public.supplier_site_compliance to authenticated;

-- -------------------------------------------------------------------------
-- 15. STORAGE
-- -------------------------------------------------------------------------
-- Ruta: <organization_id>/<supplier_id>/<document_id>/<archivo>
-- Documentos del centro: <organization_id>/site/<site_document_id>/<archivo>

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('clearvendor-documents', 'clearvendor-documents', false, 10485760,
        array['application/pdf','image/jpeg','image/png'])
on conflict (id) do nothing;

create policy cv_storage_select on storage.objects for select to authenticated
using (
  bucket_id = 'clearvendor-documents'
  and (
    private.try_uuid((storage.foldername(name))[1]) in (select private.orgs_with('read'))
    or private.try_uuid((storage.foldername(name))[2]) in (select private.my_supplier_ids())
    or ((storage.foldername(name))[2] = 'site'
        and private.try_uuid((storage.foldername(name))[1]) in
            (select s.organization_id from public.suppliers s where s.id in (select private.my_supplier_ids())))
  )
);

-- Subida: la org de la ruta debe ser gestionable por el usuario, o el
-- contratista de la ruta debe ser suyo Y pertenecer a esa org.
create policy cv_storage_insert on storage.objects for insert to authenticated
with check (
  bucket_id = 'clearvendor-documents'
  and (
    private.try_uuid((storage.foldername(name))[1]) in (select private.orgs_with('manage'))
    -- OJO: dentro de la subconsulta hay que calificar "objects.name";
    -- sin calificar se resolveria como suppliers.name (mismo error que en la 1.0).
    or exists (
      select 1 from public.suppliers s
      where s.id = private.try_uuid((storage.foldername(objects.name))[2])
        and s.organization_id = private.try_uuid((storage.foldername(objects.name))[1])
        and s.id in (select private.my_supplier_ids()))
  )
);
-- Sin UPDATE ni DELETE: cada version es un objeto nuevo (trazabilidad).

-- =========================================================================
-- FIN DE MIGRACION 1.1
-- =========================================================================

-- >>>>> 20261129000002_app_onboarding.sql
-- =========================================================================
-- CLEARVENDOR - MIGRACION 002: funciones de lectura para la aplicacion web
-- Requiere la 001 (v1.1).
--
--   * CIF normalizado (mayusculas, sin espacios ni guiones) y unico por pais,
--     para que una solicitud de partner por CIF llegue siempre a una sola empresa.
--   * create_organization valida nombre y CIF.
--   * my_organizations(): lo que ve el selector de organizacion, con las
--     capacidades ya calculadas por la base de datos (unica fuente de verdad).
--   * list_members(): equipo con email (auth.users no es legible por la API).
--   * list_partner_relationships(): relaciones con el nombre de la otra parte.
--     Sin esto el cliente no podria ver QUIEN le pide acceso (org_select solo
--     deja ver organizaciones con lectura concedida).
--   * invitation_preview(): datos minimos de una invitacion a partir del token.
-- =========================================================================

-- -------------------------------------------------------------------------
-- 1. CIF normalizado y unico
-- -------------------------------------------------------------------------

create or replace function private.norm_tax_id(t text)
returns text language sql immutable set search_path = '' as $$
  select nullif(upper(regexp_replace(coalesce(t, ''), '[^A-Za-z0-9]', '', 'g')), '');
$$;

create or replace function private.normalize_org()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.name := trim(new.name);
  new.tax_id := private.norm_tax_id(new.tax_id);
  new.country_code := upper(new.country_code);
  return new;
end; $$;

create trigger organizations_normalize before insert or update of name, tax_id, country_code
on public.organizations for each row execute function private.normalize_org();

update public.organizations set tax_id = private.norm_tax_id(tax_id) where tax_id is not null;

create unique index uq_organizations_country_tax_id
  on public.organizations(country_code, tax_id) where tax_id is not null;

-- request_client_access compara con el CIF normalizado.
create or replace function public.request_client_access(p_partner_org uuid, p_client_tax_id text,
  p_requested jsonb default '{"can_view_documents":true}'::jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare client uuid; rel uuid;
begin
  if not private.has_cap(p_partner_org, 'admin') then raise exception 'Sin permiso' using errcode = '42501'; end if;
  if not exists (select 1 from public.organizations where id = p_partner_org and is_partner) then
    raise exception 'La organizacion no esta dada de alta como partner';
  end if;
  select id into client from public.organizations
  where tax_id = private.norm_tax_id(p_client_tax_id) and status = 'active' and id <> p_partner_org;
  if client is null then return null; end if;
  insert into public.partner_relationships(partner_org_id, client_org_id, status, requested_permissions, requested_by)
  values (p_partner_org, client, 'pending', coalesce(p_requested, '{}'::jsonb), auth.uid())
  on conflict (partner_org_id, client_org_id) do update
    set status = 'pending', requested_permissions = excluded.requested_permissions,
        requested_by = excluded.requested_by, requested_at = now()
    where public.partner_relationships.status in ('rejected','revoked')
  returning id into rel;
  return rel;
end; $$;

-- -------------------------------------------------------------------------
-- 2. Alta de organizacion con validacion
-- -------------------------------------------------------------------------

create or replace function public.create_organization(
  p_name text, p_country_code char(2) default 'ES', p_tax_id text default null, p_is_partner boolean default false)
returns uuid language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); org uuid; tax text := private.norm_tax_id(p_tax_id);
begin
  if uid is null then raise exception 'No autenticado' using errcode = '42501'; end if;
  if length(trim(coalesce(p_name, ''))) < 2 or length(trim(p_name)) > 200 then
    raise exception 'El nombre debe tener entre 2 y 200 caracteres' using errcode = '22023';
  end if;
  if tax is not null and (length(tax) < 8 or length(tax) > 15) then
    raise exception 'El CIF/NIF no parece valido' using errcode = '22023';
  end if;
  if tax is not null and exists (select 1 from public.organizations
      where tax_id = tax and country_code = upper(coalesce(p_country_code, 'ES'))) then
    raise exception 'Ya existe una organizacion con ese CIF/NIF' using errcode = '23505';
  end if;
  insert into public.organizations(name, country_code, tax_id, is_partner, created_by)
  values (p_name, coalesce(p_country_code, 'ES'), tax, coalesce(p_is_partner, false), uid)
  returning id into org;
  insert into public.organization_members(organization_id, user_id, role) values (org, uid, 'owner');
  insert into public.subscriptions(organization_id, billing_org_id) values (org, org);
  return org;
end; $$;

-- -------------------------------------------------------------------------
-- 3. Selector de organizacion
-- -------------------------------------------------------------------------
-- Una fila por espacio al que el usuario puede entrar:
--   access = 'member'  -> es miembro directo (con su rol)
--   access = 'partner' -> entra en el espacio de un cliente a traves de su
--                         organizacion partner, con los permisos concedidos.
-- caps: capacidades efectivas calculadas con private.has_cap.

create or replace function public.my_organizations()
returns table (
  organization_id uuid, name text, tax_id text, is_partner boolean,
  access text, role public.membership_role,
  via_partner_org_id uuid, via_partner_name text, caps text[])
language sql stable security definer set search_path = '' as $$
  with spaces as (
    select o.id, o.name, o.tax_id, o.is_partner, 'member'::text as access, m.role,
           null::uuid as via_id, null::text as via_name
    from public.organization_members m
    join public.organizations o on o.id = m.organization_id and o.status = 'active'
    where m.user_id = (select auth.uid()) and m.status = 'active'
    union all
    select c.id, c.name, c.tax_id, c.is_partner, 'partner', pm.role, p.id, p.name
    from public.partner_relationships pr
    join public.organizations p on p.id = pr.partner_org_id and p.status = 'active' and p.is_partner
    join public.organizations c on c.id = pr.client_org_id and c.status = 'active'
    join public.organization_members pm on pm.organization_id = p.id
         and pm.user_id = (select auth.uid()) and pm.status = 'active'
    where pr.status = 'active' and pr.can_view_documents
      -- si ademas es miembro directo del cliente, basta con la fila 'member'
      and not exists (select 1 from public.organization_members dm
                      where dm.organization_id = c.id and dm.user_id = (select auth.uid()) and dm.status = 'active')
  )
  select s.id, s.name, s.tax_id, s.is_partner, s.access, s.role, s.via_id, s.via_name,
         array(select c from unnest(array['member','admin','read','manage','suppliers','review','reports']) c
               where private.has_cap(s.id, c))
  from spaces s
  order by s.access, lower(s.name);
$$;

-- -------------------------------------------------------------------------
-- 4. Equipo con email
-- -------------------------------------------------------------------------

create or replace function public.list_members(p_org uuid)
returns table (user_id uuid, email text, role public.membership_role,
               status public.record_status, created_at timestamptz, is_me boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.has_cap(p_org, 'member') then raise exception 'Sin permiso' using errcode = '42501'; end if;
  return query
    select m.user_id, u.email::text, m.role, m.status, m.created_at, m.user_id = auth.uid()
    from public.organization_members m
    join auth.users u on u.id = m.user_id
    where m.organization_id = p_org
    order by m.created_at;
end; $$;

-- -------------------------------------------------------------------------
-- 5. Relaciones partner con el nombre de la otra parte
-- -------------------------------------------------------------------------
-- side = 'client'  -> p_org es el cliente; other_* es el partner
-- side = 'partner' -> p_org es el partner; other_* es el cliente

create or replace function public.list_partner_relationships(p_org uuid)
returns table (
  id uuid, side text, other_org_id uuid, other_name text, other_tax_id text,
  status public.relationship_status,
  can_view_documents boolean, can_review_documents boolean, can_manage_documents boolean,
  can_manage_suppliers boolean, can_view_reports boolean,
  requested_permissions jsonb, requested_at timestamptz, approved_at timestamptz, revoked_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.has_cap(p_org, 'member') then raise exception 'Sin permiso' using errcode = '42501'; end if;
  return query
    select pr.id,
           case when pr.client_org_id = p_org then 'client' else 'partner' end,
           o.id, o.name, o.tax_id, pr.status,
           pr.can_view_documents, pr.can_review_documents, pr.can_manage_documents,
           pr.can_manage_suppliers, pr.can_view_reports,
           pr.requested_permissions, pr.requested_at, pr.approved_at, pr.revoked_at
    from public.partner_relationships pr
    join public.organizations o
      on o.id = case when pr.client_org_id = p_org then pr.partner_org_id else pr.client_org_id end
    where pr.client_org_id = p_org or pr.partner_org_id = p_org
    order by (pr.status = 'pending') desc, pr.requested_at desc;
end; $$;

-- -------------------------------------------------------------------------
-- 6. Vista previa de una invitacion (pantalla "Te han invitado a ...")
-- -------------------------------------------------------------------------
-- El token es secreto (256 bits), asi que quien lo tiene puede ver a que
-- organizacion invita. No devuelve el email completo, solo si coincide.

create or replace function public.invitation_preview(p_token text)
returns table (organization_name text, role public.membership_role, valid boolean, email_matches boolean)
language sql stable security definer set search_path = '' as $$
  select o.name, i.role,
         i.status = 'pending' and i.expires_at >= now(),
         lower(coalesce(auth.jwt()->>'email', '')) = i.email
  from public.member_invitations i
  join public.organizations o on o.id = i.organization_id
  where i.token_hash = private.hash_token(p_token);
$$;

-- -------------------------------------------------------------------------
-- 7. Permisos de ejecucion
-- -------------------------------------------------------------------------

revoke all on function private.norm_tax_id(text), private.normalize_org() from public, anon;
-- El trigger se ejecuta con el rol de quien edita la organizacion.
grant execute on function private.norm_tax_id(text) to authenticated;

revoke all on function public.create_organization(text, char, text, boolean),
  public.request_client_access(uuid, text, jsonb),
  public.my_organizations(), public.list_members(uuid),
  public.list_partner_relationships(uuid), public.invitation_preview(text)
  from public, anon;
grant execute on function public.create_organization(text, char, text, boolean),
  public.request_client_access(uuid, text, jsonb),
  public.my_organizations(), public.list_members(uuid),
  public.list_partner_relationships(uuid), public.invitation_preview(text)
  to authenticated;

-- >>>>> 20261129000003_cerrar_funciones_privadas.sql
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

-- >>>>> 20261129000004_permisos_explicitos.sql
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

-- >>>>> 20261130000005_proveedores_y_documentos.sql
-- =========================================================================
-- CLEARVENDOR - MIGRACION 005: proveedores y documentacion (fase 2)
-- Requiere 001-004.
--
--   * Categorias de proveedor y los documentos que exige cada categoria.
--     Al asignar una categoria a un proveedor se le crean sus requisitos
--     automaticamente (y al cambiar la categoria se ajustan).
--   * Catalogo de tipos de documento habituales en Espana (comunes a todos).
--   * Un requisito no puede repetirse para el mismo proveedor; se puede quitar.
--   * Proveedores: CIF normalizado y unico dentro de cada organizacion.
--   * Documentos: el tipo sale del requisito; si no se indica la caducidad
--     se calcula con la validez habitual del tipo.
--   * Ningun registro puede usar un tipo de documento privado de otra empresa.
--   * Vistas de cumplimiento: estado de cada requisito (vigente, por caducar,
--     caducado, pendiente de revisar, rechazado, falta) y de cada proveedor.
--
-- Fase 3 (recordatorios y portal del proveedor) se apoya en lo que ya hay:
-- requirement_compliance (que falta y que caduca), notifications.dedupe_key,
-- supplier_invitations y supplier_users.
-- =========================================================================

-- -------------------------------------------------------------------------
-- 1. CATEGORIAS DE PROVEEDOR
-- -------------------------------------------------------------------------

create table public.supplier_categories (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 100),
  description text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (organization_id, id)
);
create unique index uq_supplier_categories_name on public.supplier_categories(organization_id, lower(trim(name)));

-- Documentos que se exigen a todos los proveedores de una categoria.
create table public.category_document_types (
  organization_id uuid not null,
  category_id uuid not null,
  document_type_id uuid not null references public.document_types(id) on delete cascade,
  is_mandatory boolean not null default true,
  created_at timestamptz not null default now(),
  primary key (category_id, document_type_id),
  foreign key (organization_id, category_id) references public.supplier_categories(organization_id, id) on delete cascade
);
create index idx_category_doc_types_org on public.category_document_types(organization_id);

alter table public.suppliers add column category_id uuid;
alter table public.suppliers add constraint suppliers_category_fk
  foreign key (organization_id, category_id) references public.supplier_categories(organization_id, id)
  on delete set null (category_id);
create index idx_suppliers_category on public.suppliers(organization_id, category_id);

-- Origen del requisito: null = anadido a mano; con valor = viene de la categoria.
alter table public.document_requirements add column category_id uuid;
alter table public.document_requirements add constraint requirements_category_fk
  foreign key (organization_id, category_id) references public.supplier_categories(organization_id, id)
  on delete set null (category_id);
-- El mismo documento no se pide dos veces al mismo proveedor (para el mismo centro).
alter table public.document_requirements add constraint uq_requirement_supplier_type_site
  unique nulls not distinct (supplier_id, document_type_id, site_id);

-- -------------------------------------------------------------------------
-- 2. TIPOS DE DOCUMENTO: codigo para el catalogo comun y nombres unicos
-- (Los textos que ve el usuario llevan tildes: el fichero esta en UTF-8.)
-- -------------------------------------------------------------------------

alter table public.document_types add column code text;
create unique index uq_document_types_global_code on public.document_types(code) where is_global;
create unique index uq_document_types_org_name on public.document_types(organization_id, lower(trim(name))) where not is_global;
alter table public.document_types add constraint document_types_name_len check (length(trim(name)) between 1 and 150);

insert into public.document_types (code, name, description, default_validity_months, is_global, organization_id, country_code)
values
  ('ES_SS_CORRIENTE', 'Certificado de estar al corriente con la Seguridad Social',
   'Emitido por la TGSS. Validez habitual en coordinación de actividades: 1 mes.', 1, true, null, 'ES'),
  ('ES_AEAT_CONTRATISTAS', 'Certificado de la Agencia Tributaria para contratistas (art. 43 LGT)',
   'Certificado de estar al corriente de obligaciones tributarias. Validez: 12 meses.', 12, true, null, 'ES'),
  ('ES_RNT', 'Relación nominal de trabajadores (RNT)',
   'Antiguo TC2. Se renueva cada mes.', 1, true, null, 'ES'),
  ('ES_RC_SEGURO', 'Seguro de responsabilidad civil y justificante de pago',
   'Póliza en vigor y recibo del último pago.', 12, true, null, 'ES'),
  ('ES_PRL_MODALIDAD', 'Modalidad preventiva (concierto con servicio de prevención)',
   'Concierto con el servicio de prevención ajeno o acreditación de la modalidad elegida.', 12, true, null, 'ES'),
  ('ES_PRL_EVALUACION', 'Evaluación de riesgos y planificación preventiva',
   'De la actividad que se va a realizar. Se actualiza cuando cambian los trabajos.', null, true, null, 'ES'),
  ('ES_REA', 'Inscripción en el Registro de Empresas Acreditadas (REA)',
   'Obligatorio en construcción. Se renueva cada 3 años.', 36, true, null, 'ES'),
  ('ES_CIF', 'Tarjeta de identificación fiscal (CIF/NIF)', null, null, true, null, 'ES'),
  ('ES_CENSAL', 'Alta censal / IAE', 'Declaración censal o alta en el Impuesto de Actividades Económicas.', null, true, null, 'ES'),
  ('ES_RGPD_ENCARGO', 'Contrato de encargado del tratamiento (RGPD)',
   'Necesario si el proveedor trata datos personales por cuenta de la empresa.', null, true, null, 'ES')
on conflict (code) where is_global do nothing;

-- -------------------------------------------------------------------------
-- 3. TRIGGERS
-- -------------------------------------------------------------------------

-- 3.1 Proveedores: datos limpios.
create or replace function private.normalize_supplier()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.name := trim(new.name);
  if length(new.name) < 2 or length(new.name) > 200 then
    raise exception 'El nombre del proveedor debe tener entre 2 y 200 caracteres' using errcode = '22023';
  end if;
  new.tax_id := private.norm_tax_id(new.tax_id);
  new.email := nullif(lower(trim(coalesce(new.email, ''))), '');
  new.phone := nullif(trim(coalesce(new.phone, '')), '');
  new.country_code := upper(new.country_code);
  return new;
end; $$;
create trigger suppliers_normalize before insert or update on public.suppliers
for each row execute function private.normalize_supplier();

-- 3.2 Un tipo de documento solo puede ser comun o de la misma organizacion.
create or replace function private.check_document_type_scope()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.document_types t
                 where t.id = new.document_type_id
                   and (t.is_global or t.organization_id = new.organization_id)) then
    raise exception 'Tipo de documento no valido para esta organizacion' using errcode = '23503';
  end if;
  return new;
end; $$;
create trigger requirements_doc_type_scope before insert or update of document_type_id on public.document_requirements
for each row execute function private.check_document_type_scope();
create trigger category_doc_types_scope before insert or update of document_type_id on public.category_document_types
for each row execute function private.check_document_type_scope();

-- 3.3 Documentos: tipo desde el requisito y caducidad por defecto.
create or replace function private.prepare_document()
returns trigger language plpgsql security definer set search_path = '' as $$
declare months integer;
begin
  if new.requirement_id is not null then
    select r.document_type_id into new.document_type_id
    from public.document_requirements r
    where r.id = new.requirement_id and r.organization_id = new.organization_id;
  end if;
  if not exists (select 1 from public.document_types t
                 where t.id = new.document_type_id
                   and (t.is_global or t.organization_id = new.organization_id)) then
    raise exception 'Tipo de documento no valido para esta organizacion' using errcode = '23503';
  end if;
  if tg_op = 'INSERT' and new.expiry_date is null and new.issue_date is not null then
    select default_validity_months into months from public.document_types where id = new.document_type_id;
    if months is not null then
      new.expiry_date := (new.issue_date + make_interval(months => months))::date;
    end if;
  end if;
  return new;
end; $$;
create trigger documents_prepare before insert on public.documents
for each row execute function private.prepare_document();

-- 3.4 Requisitos que vienen de la categoria.
-- Crear los que falten para un proveedor (o para todos los de una categoria).
create or replace function private.add_category_requirements(p_category uuid, p_supplier uuid default null)
returns void language sql security definer set search_path = '' as $$
  insert into public.document_requirements(organization_id, supplier_id, document_type_id, is_mandatory, category_id, created_by)
  select s.organization_id, s.id, c.document_type_id, c.is_mandatory, c.category_id, (select auth.uid())
  from public.suppliers s
  join public.category_document_types c on c.category_id = s.category_id
  where s.category_id = p_category and (p_supplier is null or s.id = p_supplier)
  on conflict (supplier_id, document_type_id, site_id) do nothing;
$$;

-- Quitar los que venian de una categoria: si no tienen ningun documento se
-- borran; si ya tienen documentos se conservan como opcionales (historial).
create or replace function private.release_category_requirements(p_category uuid, p_supplier uuid, p_doc_type uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  delete from public.document_requirements r
  where r.category_id = p_category
    and (p_supplier is null or r.supplier_id = p_supplier)
    and (p_doc_type is null or r.document_type_id = p_doc_type)
    and not exists (select 1 from public.documents d where d.requirement_id = r.id);
  update public.document_requirements r set category_id = null, is_mandatory = false
  where r.category_id = p_category
    and (p_supplier is null or r.supplier_id = p_supplier)
    and (p_doc_type is null or r.document_type_id = p_doc_type);
end; $$;

create or replace function private.on_supplier_category()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and old.category_id is not null and old.category_id is distinct from new.category_id then
    perform private.release_category_requirements(old.category_id, new.id, null);
  end if;
  if new.category_id is not null and (tg_op = 'INSERT' or old.category_id is distinct from new.category_id) then
    perform private.add_category_requirements(new.category_id, new.id);
  end if;
  return new;
end; $$;
create trigger suppliers_category_requirements after insert or update of category_id on public.suppliers
for each row execute function private.on_supplier_category();

create or replace function private.on_category_document_type()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    perform private.add_category_requirements(new.category_id, null);
  elsif tg_op = 'UPDATE' then
    update public.document_requirements set is_mandatory = new.is_mandatory
    where category_id = new.category_id and document_type_id = new.document_type_id;
  elsif tg_op = 'DELETE' then
    -- Si se borra la categoria entera, la FK ya deja los requisitos sin categoria.
    if exists (select 1 from public.supplier_categories where id = old.category_id) then
      perform private.release_category_requirements(old.category_id, null, old.document_type_id);
    end if;
  end if;
  return coalesce(new, old);
end; $$;
create trigger category_doc_types_sync after insert or update or delete on public.category_document_types
for each row execute function private.on_category_document_type();

-- 3.5 Fechas, inmutabilidad de organizacion y auditoria en las tablas nuevas.
create trigger supplier_categories_updated_at before update on public.supplier_categories
for each row execute function private.set_updated_at();
create trigger supplier_categories_lock_tenant before update on public.supplier_categories
for each row execute function private.lock_tenant();
create trigger category_document_types_lock_tenant before update on public.category_document_types
for each row execute function private.lock_tenant();

create trigger audit_supplier_categories after insert or update or delete on public.supplier_categories
for each row execute function private.audit_row();
create trigger audit_category_document_types after insert or delete on public.category_document_types
for each row execute function private.audit_row();
create trigger audit_document_requirements after insert or delete on public.document_requirements
for each row execute function private.audit_row();
create trigger audit_documents_update after update on public.documents
for each row execute function private.audit_row();

-- Funciones internas: cerradas (los triggers no necesitan permiso de ejecucion).
revoke all on function private.normalize_supplier(), private.check_document_type_scope(),
  private.prepare_document(), private.add_category_requirements(uuid, uuid),
  private.release_category_requirements(uuid, uuid, uuid), private.on_supplier_category(),
  private.on_category_document_type()
  from public, anon, authenticated;

-- -------------------------------------------------------------------------
-- 4. SEGURIDAD (RLS y permisos de tabla)
-- -------------------------------------------------------------------------

alter table public.supplier_categories enable row level security;
alter table public.category_document_types enable row level security;

-- Categorias: las ve quien puede consultar; las gestiona quien gestiona requisitos.
create policy categories_select on public.supplier_categories for select to authenticated
using (organization_id in (select private.orgs_with('read')));
create policy categories_insert on public.supplier_categories for insert to authenticated
with check (organization_id in (select private.orgs_with('manage')));
create policy categories_update on public.supplier_categories for update to authenticated
using (organization_id in (select private.orgs_with('manage')))
with check (organization_id in (select private.orgs_with('manage')));
create policy categories_delete on public.supplier_categories for delete to authenticated
using (organization_id in (select private.orgs_with('manage')));

create policy category_doc_types_select on public.category_document_types for select to authenticated
using (organization_id in (select private.orgs_with('read')));
create policy category_doc_types_insert on public.category_document_types for insert to authenticated
with check (organization_id in (select private.orgs_with('manage')));
create policy category_doc_types_update on public.category_document_types for update to authenticated
using (organization_id in (select private.orgs_with('manage')))
with check (organization_id in (select private.orgs_with('manage')));
create policy category_doc_types_delete on public.category_document_types for delete to authenticated
using (organization_id in (select private.orgs_with('manage')));

-- Quitar un requisito a un proveedor (los documentos ya subidos se conservan).
create policy requirements_delete on public.document_requirements for delete to authenticated
using (organization_id in (select private.orgs_with('manage')));

revoke all on public.supplier_categories, public.category_document_types from anon;
grant select, insert, update, delete on public.supplier_categories, public.category_document_types to authenticated;
grant delete on public.document_requirements to authenticated;
grant all on public.supplier_categories, public.category_document_types to service_role;

-- -------------------------------------------------------------------------
-- 5. VISTAS DE CUMPLIMIENTO (respetan los permisos de quien consulta)
-- -------------------------------------------------------------------------
-- Estado de un requisito:
--   valid          hay un documento aceptado que no caduca en los proximos 30 dias
--   expiring       hay un documento aceptado que caduca en 30 dias o menos
--   pending_review el ultimo documento subido esta pendiente de revisar
--   expired        el documento aceptado ha caducado
--   rejected       el ultimo documento fue rechazado
--   missing        no hay ningun documento

create view public.requirement_compliance with (security_invoker = true) as
select r.id as requirement_id, r.organization_id, r.supplier_id, r.site_id, r.document_type_id,
       t.name as document_type_name, t.default_validity_months,
       r.is_mandatory, r.category_id, r.description, r.due_date, r.created_at,
       ok.id as current_document_id, ok.expiry_date as current_expiry_date,
       lst.id as latest_document_id, lst.status as latest_document_status, lst.uploaded_at as latest_uploaded_at,
       case
         when ok.id is not null and (ok.expiry_date is null or ok.expiry_date > current_date + 30) then 'valid'
         when ok.id is not null and ok.expiry_date >= current_date then 'expiring'
         when lst.status in ('received','in_review') then 'pending_review'
         when ok.id is not null then 'expired'
         when lst.status = 'rejected' then 'rejected'
         else 'missing'
       end as compliance_status,
       ok.expiry_date - current_date as days_to_expiry
from public.document_requirements r
join public.document_types t on t.id = r.document_type_id
left join lateral (
  select d.id, d.expiry_date from public.documents d
  where d.organization_id = r.organization_id and d.requirement_id = r.id and d.status = 'accepted'
  order by d.expiry_date desc nulls first, d.uploaded_at desc
  limit 1) ok on true
left join lateral (
  select d.id, d.status, d.uploaded_at from public.documents d
  where d.organization_id = r.organization_id and d.requirement_id = r.id
  order by d.uploaded_at desc, d.created_at desc
  limit 1) lst on true;

-- Estado de cada proveedor (solo cuentan los requisitos obligatorios):
--   compliant       todo vigente
--   expiring        todo vigente, pero algo caduca en 30 dias o menos
--   not_compliant   falta, ha caducado, esta rechazado o pendiente de revisar algun documento
--   no_requirements todavia no se le pide ningun documento
create view public.supplier_compliance with (security_invoker = true) as
select s.id as supplier_id, s.organization_id, s.name, s.tax_id, s.email, s.phone, s.status,
       s.category_id, c.name as category_name, s.created_at,
       count(rc.requirement_id) filter (where rc.is_mandatory) as mandatory_total,
       count(rc.requirement_id) filter (where rc.is_mandatory and rc.compliance_status = 'valid') as valid_count,
       count(rc.requirement_id) filter (where rc.is_mandatory and rc.compliance_status = 'expiring') as expiring_count,
       count(rc.requirement_id) filter (where rc.is_mandatory and rc.compliance_status = 'pending_review') as pending_review_count,
       count(rc.requirement_id) filter (where rc.is_mandatory and rc.compliance_status = 'expired') as expired_count,
       count(rc.requirement_id) filter (where rc.is_mandatory and rc.compliance_status = 'rejected') as rejected_count,
       count(rc.requirement_id) filter (where rc.is_mandatory and rc.compliance_status = 'missing') as missing_count,
       min(rc.current_expiry_date) filter (where rc.is_mandatory and rc.compliance_status in ('valid','expiring')) as next_expiry_date,
       case
         when count(rc.requirement_id) filter (where rc.is_mandatory) = 0 then 'no_requirements'
         when count(rc.requirement_id) filter (where rc.is_mandatory and rc.compliance_status not in ('valid','expiring')) > 0 then 'not_compliant'
         when count(rc.requirement_id) filter (where rc.is_mandatory and rc.compliance_status = 'expiring') > 0 then 'expiring'
         else 'compliant'
       end as overall_status
from public.suppliers s
left join public.supplier_categories c on c.id = s.category_id
left join public.requirement_compliance rc on rc.supplier_id = s.id and rc.organization_id = s.organization_id
group by s.id, c.name;

revoke all on public.requirement_compliance, public.supplier_compliance from anon;
grant select on public.requirement_compliance, public.supplier_compliance to authenticated;
grant select on public.requirement_compliance, public.supplier_compliance to service_role;

commit;
