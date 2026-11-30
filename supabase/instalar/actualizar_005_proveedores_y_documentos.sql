-- =========================================================================
-- CLEARVENDOR - ACTUALIZACION 005: proveedores_y_documentos
-- Fichero generado por scripts/build-install.sh: NO editar a mano.
-- Pegar entero en Supabase > SQL Editor y pulsar Run, UNA SOLA VEZ, en un
-- proyecto que ya tiene instaladas las actualizaciones anteriores.
-- Se ejecuta en una transaccion: o se aplica todo o nada.
-- =========================================================================
begin;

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
