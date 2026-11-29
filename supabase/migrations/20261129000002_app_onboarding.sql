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
