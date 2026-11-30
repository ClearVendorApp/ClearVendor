-- =========================================================================
-- CLEARVENDOR - VERIFICACION EN EL SUPABASE REAL
--
-- Pegar en Supabase > SQL Editor y pulsar "Run" DESPUES de instalar las
-- migraciones. Crea usuarios y empresas de prueba, comprueba que ninguna
-- empresa ve datos de otra y DESHACE TODO al terminar: no deja ningun dato.
--
-- El resultado es una tabla. La primera fila es el resumen ("pasan / fallan").
-- =========================================================================

create temp table if not exists cv_verificacion (n int, resultado text, prueba text, detalle text);
truncate cv_verificacion;

do $verificacion$
declare
  res jsonb := '[]'::jsonb;
  -- usuarios de prueba (no existen fuera de esta comprobacion)
  ua uuid := 'c1ea0000-0000-4000-8000-00000000000a'; -- owner del cliente
  ub uuid := 'c1ea0000-0000-4000-8000-00000000000b'; -- revisor del cliente
  up uuid := 'c1ea0000-0000-4000-8000-00000000000c'; -- owner del partner PRL
  ud uuid := 'c1ea0000-0000-4000-8000-00000000000d'; -- otra empresa ajena
  org_c uuid; org_p uuid; org_d uuid; rel uuid; sup uuid; tok text; n int; ok boolean; obj text;
  cat uuid; doc uuid := 'c1ea0000-0000-4000-8000-0000000000f2';
begin
  begin -- todo lo de dentro se deshace al final

    -- ---------- Entorno ----------
    res := res || jsonb_build_object('l', 'Seguridad por filas activada en todas las tablas',
      'ok', not exists (select 1 from pg_tables where schemaname = 'public' and not rowsecurity),
      'd', (select string_agg(tablename, ', ') from pg_tables where schemaname = 'public' and not rowsecurity));
    res := res || jsonb_build_object('l', 'Visitantes sin sesion (anon) no tienen acceso a ninguna tabla',
      'ok', not exists (select 1 from information_schema.role_table_grants where grantee = 'anon' and table_schema = 'public'),
      'd', (select string_agg(distinct table_name, ', ') from information_schema.role_table_grants where grantee = 'anon' and table_schema = 'public'));
    res := res || jsonb_build_object('l', 'Visitantes sin sesion (anon) no pueden ejecutar funciones de la app',
      'ok', not exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace
                        where s.nspname in ('public','private')
                          and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
                          and has_function_privilege('anon', p.oid, 'execute')),
      'd', (select string_agg(s.nspname || '.' || p.proname, ', ') from pg_proc p join pg_namespace s on s.oid = p.pronamespace
            where s.nspname in ('public','private')
              and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
              and has_function_privilege('anon', p.oid, 'execute')));
    res := res || jsonb_build_object('l', 'El almacen de documentos existe y es privado',
      'ok', exists (select 1 from storage.buckets where id = 'clearvendor-documents' and not public), 'd', null);

    insert into auth.users (id, email) values
      (ua, 'ana@prueba.clearvendor.invalid'), (ub, 'beto@prueba.clearvendor.invalid'),
      (up, 'pilar@prueba.clearvendor.invalid'), (ud, 'dani@prueba.clearvendor.invalid');

    -- ---------- Ana da de alta su empresa ----------
    perform set_config('request.jwt.claim.sub', ua::text, true);
    perform set_config('request.jwt.claims', json_build_object('sub', ua, 'email', 'ana@prueba.clearvendor.invalid', 'role', 'authenticated')::text, true);
    set local role authenticated;
    org_c := public.create_organization('Cliente Prueba SA', 'ES', 'ZZ-9999999A');
    res := res || jsonb_build_object('l', 'Alta: Ana es propietaria de su empresa',
      'ok', exists (select 1 from public.organization_members where organization_id = org_c and user_id = ua and role = 'owner'), 'd', null);
    res := res || jsonb_build_object('l', 'Alta: CIF guardado normalizado',
      'ok', (select tax_id from public.organizations where id = org_c) = 'ZZ9999999A', 'd', null);
    begin
      insert into public.organizations (name) values ('Atajo SL');
      res := res || jsonb_build_object('l', 'No se puede crear una empresa saltandose el alta segura', 'ok', false, 'd', 'Se pudo insertar');
    exception when others then
      res := res || jsonb_build_object('l', 'No se puede crear una empresa saltandose el alta segura', 'ok', true, 'd', sqlerrm);
    end;
    begin
      update public.organizations set is_partner = true where id = org_c;
      res := res || jsonb_build_object('l', 'Una empresa no puede convertirse en partner por su cuenta', 'ok', false, 'd', 'Se pudo actualizar');
    exception when others then
      res := res || jsonb_build_object('l', 'Una empresa no puede convertirse en partner por su cuenta', 'ok', true, 'd', sqlerrm);
    end;
    insert into public.suppliers (organization_id, name, tax_id) values (org_c, 'Contrata Prueba SL', 'ZZ8888888B') returning id into sup;
    select token into tok from public.invite_member(org_c, 'beto@prueba.clearvendor.invalid', 'reviewer');

    -- ---------- Proveedores y documentos (fase 2) ----------
    res := res || jsonb_build_object('l', 'Catalogo de tipos de documento comunes instalado',
      'ok', (select count(*) from public.document_types where is_global) >= 10, 'd', null);
    insert into public.supplier_categories (organization_id, name) values (org_c, 'Categoria Prueba') returning id into cat;
    insert into public.category_document_types (organization_id, category_id, document_type_id)
      select org_c, cat, id from public.document_types where code = 'ES_SS_CORRIENTE';
    update public.suppliers set category_id = cat where id = sup;
    res := res || jsonb_build_object('l', 'Proveedores: al asignar la categoria se piden sus documentos',
      'ok', exists (select 1 from public.requirement_compliance where supplier_id = sup and compliance_status = 'missing'), 'd', null);
    res := res || jsonb_build_object('l', 'Proveedor sin documentos: aparece como no al dia',
      'ok', (select overall_status from public.supplier_compliance where supplier_id = sup) = 'not_compliant', 'd', null);
    insert into public.documents (id, organization_id, supplier_id, requirement_id, document_type_id, file_name, storage_path, expiry_date, uploaded_by)
      select doc, org_c, sup, r.id, r.document_type_id, 'ss.pdf', org_c::text || '/' || sup::text || '/' || doc::text || '/ss.pdf',
             current_date + 90, ua
      from public.document_requirements r where r.supplier_id = sup;
    perform public.review_document(doc, 'accepted');
    res := res || jsonb_build_object('l', 'Documento aceptado y vigente: el proveedor pasa a estar al dia',
      'ok', (select overall_status from public.supplier_compliance where supplier_id = sup) = 'compliant', 'd', null);
    reset role;

    -- archivo en Storage del cliente (lo crea el sistema, como si se hubiera subido)
    obj := org_c::text || '/' || sup::text || '/c1ea0000-0000-4000-8000-0000000000f1/prueba.pdf';
    insert into storage.objects (bucket_id, name) values ('clearvendor-documents', obj);

    -- ---------- Beto acepta la invitacion ----------
    perform set_config('request.jwt.claim.sub', ub::text, true);
    perform set_config('request.jwt.claims', json_build_object('sub', ub, 'email', 'beto@prueba.clearvendor.invalid', 'role', 'authenticated')::text, true);
    set local role authenticated;
    perform public.accept_member_invitation(tok);
    res := res || jsonb_build_object('l', 'Invitacion: Beto entra como revisor',
      'ok', (select role = 'reviewer' from public.my_organizations() where organization_id = org_c), 'd', null);
    begin
      perform public.set_member_role(org_c, ub, 'owner');
      res := res || jsonb_build_object('l', 'Un revisor no puede subirse el rol', 'ok', false, 'd', 'Se pudo');
    exception when others then
      res := res || jsonb_build_object('l', 'Un revisor no puede subirse el rol', 'ok', true, 'd', sqlerrm);
    end;
    reset role;

    -- ---------- Dani, de otra empresa, no ve nada ----------
    perform set_config('request.jwt.claim.sub', ud::text, true);
    perform set_config('request.jwt.claims', json_build_object('sub', ud, 'email', 'dani@prueba.clearvendor.invalid', 'role', 'authenticated')::text, true);
    set local role authenticated;
    org_d := public.create_organization('Otra Prueba SL', 'ES', 'ZZ7777777C');
    begin
      perform public.accept_member_invitation(tok);
      res := res || jsonb_build_object('l', 'Una invitacion usada no sirve a otra persona', 'ok', false, 'd', 'Se pudo');
    exception when others then
      res := res || jsonb_build_object('l', 'Una invitacion usada no sirve a otra persona', 'ok', true, 'd', sqlerrm);
    end;
    res := res || jsonb_build_object('l', 'Otra empresa no ve la ficha del cliente',
      'ok', not exists (select 1 from public.organizations where id = org_c), 'd', null);
    res := res || jsonb_build_object('l', 'Otra empresa no ve los contratistas del cliente',
      'ok', not exists (select 1 from public.suppliers where organization_id = org_c), 'd', null);
    res := res || jsonb_build_object('l', 'Otra empresa no ve el estado de los proveedores ni las categorias del cliente',
      'ok', not exists (select 1 from public.supplier_compliance where organization_id = org_c)
            and not exists (select 1 from public.requirement_compliance where organization_id = org_c)
            and not exists (select 1 from public.supplier_categories where organization_id = org_c), 'd', null);
    res := res || jsonb_build_object('l', 'Otra empresa no ve los archivos del cliente',
      'ok', not exists (select 1 from storage.objects where name = obj), 'd', null);
    begin
      insert into public.organization_members (organization_id, user_id, role) values (org_c, ud, 'owner');
      res := res || jsonb_build_object('l', 'Nadie puede meterse como propietario en otra empresa', 'ok', false, 'd', 'Se pudo insertar');
    exception when others then
      res := res || jsonb_build_object('l', 'Nadie puede meterse como propietario en otra empresa', 'ok', true, 'd', sqlerrm);
    end;
    begin
      insert into storage.objects (bucket_id, name) values ('clearvendor-documents', org_c::text || '/' || sup::text || '/x/intruso.pdf');
      res := res || jsonb_build_object('l', 'Otra empresa no puede subir archivos al cliente', 'ok', false, 'd', 'Se pudo subir');
    exception when others then
      res := res || jsonb_build_object('l', 'Otra empresa no puede subir archivos al cliente', 'ok', true, 'd', sqlerrm);
    end;
    reset role;

    -- ---------- Pilar, partner PRL ----------
    perform set_config('request.jwt.claim.sub', up::text, true);
    perform set_config('request.jwt.claims', json_build_object('sub', up, 'email', 'pilar@prueba.clearvendor.invalid', 'role', 'authenticated')::text, true);
    set local role authenticated;
    org_p := public.create_organization('Prevencion Prueba SL', 'ES', 'ZZ6666666D', true);
    rel := public.request_client_access(org_p, 'zz9999999a');
    res := res || jsonb_build_object('l', 'Partner: la solicitud por CIF llega al cliente', 'ok', rel is not null, 'd', null);
    res := res || jsonb_build_object('l', 'Partner: con la solicitud pendiente no ve nada',
      'ok', not exists (select 1 from public.suppliers where organization_id = org_c)
            and not exists (select 1 from storage.objects where name = obj), 'd', null);
    begin
      update public.partner_relationships set status = 'active', can_view_documents = true where id = rel;
      get diagnostics n = row_count;
      res := res || jsonb_build_object('l', 'Partner: no puede aprobarse a si mismo', 'ok', n = 0, 'd', 'filas cambiadas: ' || n);
    exception when others then
      res := res || jsonb_build_object('l', 'Partner: no puede aprobarse a si mismo', 'ok', true, 'd', sqlerrm);
    end;
    begin
      perform public.set_partner_permissions(rel, true, true, true, true, true);
      res := res || jsonb_build_object('l', 'Partner: no puede concederse permisos', 'ok', false, 'd', 'Se pudo');
    exception when others then
      res := res || jsonb_build_object('l', 'Partner: no puede concederse permisos', 'ok', true, 'd', sqlerrm);
    end;
    reset role;

    -- ---------- Ana aprueba solo consulta ----------
    perform set_config('request.jwt.claim.sub', ua::text, true);
    perform set_config('request.jwt.claims', json_build_object('sub', ua, 'email', 'ana@prueba.clearvendor.invalid', 'role', 'authenticated')::text, true);
    set local role authenticated;
    res := res || jsonb_build_object('l', 'Cliente: ve quien le pide acceso',
      'ok', exists (select 1 from public.list_partner_relationships(org_c) where id = rel and other_name = 'Prevencion Prueba SL'), 'd', null);
    perform public.set_partner_permissions(rel, true, false, false, false, false);
    reset role;

    perform set_config('request.jwt.claim.sub', up::text, true);
    perform set_config('request.jwt.claims', json_build_object('sub', up, 'email', 'pilar@prueba.clearvendor.invalid', 'role', 'authenticated')::text, true);
    set local role authenticated;
    res := res || jsonb_build_object('l', 'Partner aprobado: ve contratistas y archivos del cliente',
      'ok', exists (select 1 from public.suppliers where organization_id = org_c)
            and exists (select 1 from storage.objects where name = obj), 'd', null);
    res := res || jsonb_build_object('l', 'Partner aprobado: no ve el equipo del cliente',
      'ok', not exists (select 1 from public.organization_members where organization_id = org_c), 'd', null);
    res := res || jsonb_build_object('l', 'Partner con solo consulta: no puede revisar ni gestionar',
      'ok', (select not caps && array['review','manage','suppliers','admin','member'] from public.my_organizations() where organization_id = org_c), 'd', null);
    begin
      insert into public.suppliers (organization_id, name) values (org_c, 'Intrusa SL');
      res := res || jsonb_build_object('l', 'Partner con solo consulta: no puede crear contratistas', 'ok', false, 'd', 'Se pudo');
    exception when others then
      res := res || jsonb_build_object('l', 'Partner con solo consulta: no puede crear contratistas', 'ok', true, 'd', sqlerrm);
    end;
    reset role;

    -- ---------- Ana revoca ----------
    perform set_config('request.jwt.claim.sub', ua::text, true);
    perform set_config('request.jwt.claims', json_build_object('sub', ua, 'email', 'ana@prueba.clearvendor.invalid', 'role', 'authenticated')::text, true);
    set local role authenticated;
    perform public.revoke_partner(rel);
    reset role;
    perform set_config('request.jwt.claim.sub', up::text, true);
    perform set_config('request.jwt.claims', json_build_object('sub', up, 'email', 'pilar@prueba.clearvendor.invalid', 'role', 'authenticated')::text, true);
    set local role authenticated;
    res := res || jsonb_build_object('l', 'Revocado: el partner deja de ver datos y archivos al instante',
      'ok', not exists (select 1 from public.suppliers where organization_id = org_c)
            and not exists (select 1 from storage.objects where name = obj)
            and not exists (select 1 from public.my_organizations() where organization_id = org_c), 'd', null);
    reset role;

    raise exception 'cv_fin_deshacer';
  exception when others then
    if sqlerrm <> 'cv_fin_deshacer' then
      res := res || jsonb_build_object('l', 'La comprobacion se detuvo por un error inesperado', 'ok', false, 'd', sqlerrm);
    end if;
  end;

  insert into cv_verificacion
  select i::int, case when (e->>'ok')::boolean then 'OK' else 'FALLO' end, e->>'l', e->>'d'
  from jsonb_array_elements(res) with ordinality as t(e, i);
end
$verificacion$;

select 0 as n,
       case when count(*) filter (where resultado = 'FALLO') = 0 then 'TODO OK' else 'HAY FALLOS' end as resultado,
       'Resumen: ' || count(*) filter (where resultado = 'OK') || ' pasan, '
         || count(*) filter (where resultado = 'FALLO') || ' fallan' as prueba,
       'No se ha guardado ningun dato de prueba' as detalle
from cv_verificacion
union all
select * from cv_verificacion
order by n;
