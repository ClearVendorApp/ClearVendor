-- Pruebas de la migracion 005 (proveedores, documentos requeridos y cumplimiento).
-- Se ejecuta sobre una base limpia: stub + todas las migraciones.
\set ON_ERROR_STOP 1
\pset footer off
\o /dev/null
create table public.t_results (n serial, label text, ok boolean, detail text);
grant all on public.t_results to authenticated; grant usage on sequence t_results_n_seq to authenticated;
create function public.t_ok(label text, cond boolean, detail text default null) returns void language sql as
$$ insert into public.t_results(label, ok, detail) values (label, coalesce(cond,false), detail) $$;
create function public.t_raises(label text, stmt text) returns void language plpgsql as $$
begin
  begin execute stmt;
  exception when others then
    insert into public.t_results(label, ok, detail) values (label, true, sqlerrm); return;
  end;
  insert into public.t_results(label, ok, detail) values (label, false, 'NO FALLO: ' || stmt);
end $$;
-- Ejecuta y devuelve cuantas filas ha cambiado (para comprobar que RLS bloquea en silencio).
create function public.t_rows(stmt text) returns int language plpgsql as $$
declare n int; begin execute stmt; get diagnostics n = row_count; return n; end $$;
create function public.t_as(uid uuid, email text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', uid::text, false),
         set_config('request.jwt.claims', json_build_object('sub', uid, 'email', email)::text, false);
$$;
grant execute on function public.t_ok(text,boolean,text), public.t_raises(text,text), public.t_rows(text),
  public.t_as(uuid,text) to authenticated;

insert into auth.users values
 ('00000000-0000-0000-0000-00000000000a','a@cliente.es'),
 ('00000000-0000-0000-0000-00000000000b','v@cliente.es'),
 ('00000000-0000-0000-0000-00000000000c','p@prl.es'),
 ('00000000-0000-0000-0000-00000000000d','d@otra.es'),
 ('00000000-0000-0000-0000-00000000000e','r@cliente.es');

\set A '00000000-0000-0000-0000-00000000000a'
\set V '00000000-0000-0000-0000-00000000000b'
\set P '00000000-0000-0000-0000-00000000000c'
\set D '00000000-0000-0000-0000-00000000000d'
\set R '00000000-0000-0000-0000-00000000000e'

set role authenticated;

-- ---------- Preparacion: cliente con owner, consulta y revisor; otra empresa; partner ----------
select t_as(:'A','a@cliente.es');
select create_organization('Cliente SA','ES','A11111111') as org_c \gset
select token as tok_v from invite_member(:'org_c','v@cliente.es','viewer') \gset
select token as tok_r from invite_member(:'org_c','r@cliente.es','reviewer') \gset
select t_as(:'V','v@cliente.es'); select accept_member_invitation(:'tok_v');
select t_as(:'R','r@cliente.es'); select accept_member_invitation(:'tok_r');
select t_as(:'D','d@otra.es');
select create_organization('Otra SL','ES','D44444444') as org_d \gset
select t_as(:'P','p@prl.es');
select create_organization('Prevencion SL','ES','P55555555', true) as org_p \gset
select request_client_access(:'org_p','A11111111') as rel \gset

-- ---------- Catalogo comun ----------
select t_as(:'A','a@cliente.es');
select t_ok('Catalogo comun: 10 tipos de documento visibles para cualquier empresa',
  (select count(*) from document_types where is_global) = 10);
select id as dt_ss from document_types where code = 'ES_SS_CORRIENTE' \gset
select id as dt_rc from document_types where code = 'ES_RC_SEGURO' \gset
select id as dt_aeat from document_types where code = 'ES_AEAT_CONTRATISTAS' \gset
select id as dt_cif from document_types where code = 'ES_CIF' \gset
select t_ok('Nadie puede editar el catalogo comun (sin filas afectadas)',
  t_rows(format($$update document_types set name='x' where id=%L$$, :'dt_ss')) = 0);

-- ---------- Categorias ----------
insert into supplier_categories(organization_id, name) values (:'org_c','Limpieza') returning id as cat_l \gset
insert into supplier_categories(organization_id, name) values (:'org_c','Mantenimiento') returning id as cat_m \gset
select t_raises('Categoria con nombre repetido rechazada',
  format($$insert into supplier_categories(organization_id, name) values (%L,' limpieza ')$$, :'org_c'));
insert into category_document_types(organization_id, category_id, document_type_id, is_mandatory) values
  (:'org_c', :'cat_l', :'dt_ss', true), (:'org_c', :'cat_l', :'dt_rc', false),
  (:'org_c', :'cat_m', :'dt_aeat', true);

-- ---------- Proveedores ----------
insert into suppliers(organization_id, name, tax_id, email, category_id, created_by)
values (:'org_c','  Limpiezas Sol SL ',' b-1234 5678 ',' Info@Sol.ES ', :'cat_l', :'A') returning id as sup1 \gset
select t_ok('Proveedor: nombre, CIF y email normalizados',
  (select name='Limpiezas Sol SL' and tax_id='B12345678' and email='info@sol.es' from suppliers where id=:'sup1'));
select t_raises('Proveedor con CIF repetido en la misma empresa rechazado',
  format($$insert into suppliers(organization_id, name, tax_id) values (%L,'Copia SL','b12345678')$$, :'org_c'));
select t_raises('Proveedor sin nombre rechazado',
  format($$insert into suppliers(organization_id, name) values (%L,' ')$$, :'org_c'));
select t_ok('Al asignar la categoria se crean sus requisitos',
  (select count(*) from document_requirements where supplier_id=:'sup1' and category_id=:'cat_l') = 2);
select t_ok('Los requisitos copian si son obligatorios',
  (select is_mandatory from document_requirements where supplier_id=:'sup1' and document_type_id=:'dt_rc') = false);
select t_raises('El mismo documento no se pide dos veces al mismo proveedor',
  format($$insert into document_requirements(organization_id, supplier_id, document_type_id) values (%L,%L,%L)$$,
         :'org_c', :'sup1', :'dt_ss'));
insert into document_requirements(organization_id, supplier_id, document_type_id, created_by)
values (:'org_c', :'sup1', :'dt_cif', :'A') returning id as req_cif \gset
select id as req_ss from document_requirements where supplier_id=:'sup1' and document_type_id=:'dt_ss' \gset
select id as req_rc from document_requirements where supplier_id=:'sup1' and document_type_id=:'dt_rc' \gset

select t_ok('Sin documentos: el proveedor no esta al dia y le faltan 2 obligatorios',
  (select overall_status='not_compliant' and mandatory_total=2 and missing_count=2 from supplier_compliance where supplier_id=:'sup1'));
insert into suppliers(organization_id, name) values (:'org_c','Sin Requisitos SL') returning id as sup0 \gset
select t_ok('Proveedor sin requisitos aparece como "sin documentos pedidos"',
  (select overall_status from supplier_compliance where supplier_id=:'sup0') = 'no_requirements');

-- ---------- Tipos propios y aislamiento del catalogo ----------
insert into document_types(organization_id, name, default_validity_months) values (:'org_c','Formacion en altura', 24)
returning id as dt_own \gset
select t_raises('Tipo propio con nombre repetido rechazado',
  format($$insert into document_types(organization_id, name) values (%L,'formacion en altura')$$, :'org_c'));
select t_raises('No se puede crear un tipo "comun" desde la aplicacion',
  $$insert into document_types(name, is_global) values ('Falso comun', true)$$);

select t_as(:'D','d@otra.es');
insert into suppliers(organization_id, name, tax_id) values (:'org_d','Proveedor D','B12345678') returning id as sup_d \gset
select t_ok('El mismo CIF de proveedor puede existir en otra empresa', :'sup_d' is not null);
select t_ok('Otra empresa no ve los tipos propios del cliente', not exists (select 1 from document_types where id=:'dt_own'));
select t_raises('Otra empresa no puede usar un tipo propio del cliente',
  format($$insert into document_requirements(organization_id, supplier_id, document_type_id) values (%L,%L,%L)$$,
         :'org_d', :'sup_d', :'dt_own'));
select t_ok('Otra empresa no ve proveedores, categorias ni cumplimiento del cliente',
  not exists (select 1 from supplier_compliance where organization_id=:'org_c')
  and not exists (select 1 from requirement_compliance where organization_id=:'org_c')
  and not exists (select 1 from supplier_categories where organization_id=:'org_c')
  and not exists (select 1 from category_document_types where organization_id=:'org_c'));
select t_raises('Otra empresa no puede anadir documentos a una categoria del cliente',
  format($$insert into category_document_types(organization_id, category_id, document_type_id) values (%L,%L,%L)$$,
         :'org_c', :'cat_l', :'dt_aeat'));
select t_raises('Otra empresa no puede colgar una categoria del cliente en la suya',
  format($$insert into category_document_types(organization_id, category_id, document_type_id) values (%L,%L,%L)$$,
         :'org_d', :'cat_l', :'dt_aeat'));
select t_ok('Otra empresa no puede borrar requisitos del cliente',
  t_rows(format($$delete from document_requirements where id=%L$$, :'req_cif')) = 0);
select t_ok('Otra empresa no puede borrar categorias del cliente',
  t_rows(format($$delete from supplier_categories where id=%L$$, :'cat_l')) = 0);

-- ---------- Subida de documentos ----------
select t_as(:'A','a@cliente.es');
select gen_random_uuid() as doc1 \gset
insert into storage.objects(bucket_id, name) values ('clearvendor-documents', :'org_c'||'/'||:'sup1'||'/'||:'doc1'||'/ss.pdf');
insert into documents(id, organization_id, supplier_id, requirement_id, document_type_id, file_name, storage_path,
                      issue_date, uploaded_by)
values (:'doc1', :'org_c', :'sup1', :'req_ss', :'dt_cif', 'ss.pdf', :'org_c'||'/'||:'sup1'||'/'||:'doc1'||'/ss.pdf',
        date '2026-01-15', :'A');
select t_ok('El tipo del documento lo marca el requisito', (select document_type_id from documents where id=:'doc1') = :'dt_ss');
select t_ok('Sin caducidad escrita se calcula con la validez del tipo (1 mes)',
  (select expiry_date from documents where id=:'doc1') = date '2026-02-15');
select t_ok('Documento recien subido: pendiente de revisar',
  (select compliance_status from requirement_compliance where requirement_id=:'req_ss') = 'pending_review');
select t_raises('No se puede registrar un documento fuera de la carpeta de su proveedor',
  format($$insert into documents(organization_id, supplier_id, requirement_id, document_type_id, file_name, storage_path, uploaded_by)
           values (%L,%L,%L,%L,'x.pdf',%L,%L)$$, :'org_c', :'sup1', :'req_ss', :'dt_ss', :'org_d'||'/x/y/x.pdf', :'A'));
select t_raises('No se puede subir un documento ya aceptado (debe revisarse)',
  format($$insert into documents(id, organization_id, supplier_id, requirement_id, document_type_id, file_name, storage_path, status, uploaded_by)
           values ('00000000-0000-0000-0000-0000000000f9',%L,%L,%L,%L,'x.pdf',%L,'accepted',%L)$$,
         :'org_c', :'sup1', :'req_ss', :'dt_ss', :'org_c'||'/'||:'sup1'||'/00000000-0000-0000-0000-0000000000f9/x.pdf', :'A'));
select t_raises('Fecha de caducidad anterior a la de emision rechazada',
  format($$insert into documents(id, organization_id, supplier_id, requirement_id, document_type_id, file_name, storage_path, issue_date, expiry_date, uploaded_by)
           values ('00000000-0000-0000-0000-0000000000f8',%L,%L,%L,%L,'x.pdf',%L,date '2026-05-01',date '2026-04-01',%L)$$,
         :'org_c', :'sup1', :'req_ss', :'dt_ss', :'org_c'||'/'||:'sup1'||'/00000000-0000-0000-0000-0000000000f8/x.pdf', :'A'));

-- Usuario de consulta: ve pero no toca.
select t_as(:'V','v@cliente.es');
select t_ok('Consulta ve el estado de los proveedores', exists (select 1 from supplier_compliance where supplier_id=:'sup1'));
select t_raises('Consulta no puede dar de alta proveedores',
  format($$insert into suppliers(organization_id, name) values (%L,'Nuevo SL')$$, :'org_c'));
select t_raises('Consulta no puede subir documentos',
  format($$insert into documents(id, organization_id, supplier_id, requirement_id, document_type_id, file_name, storage_path, uploaded_by)
           values ('00000000-0000-0000-0000-0000000000f7',%L,%L,%L,%L,'x.pdf',%L,%L)$$,
         :'org_c', :'sup1', :'req_ss', :'dt_ss', :'org_c'||'/'||:'sup1'||'/00000000-0000-0000-0000-0000000000f7/x.pdf', :'V'));
select t_raises('Consulta no puede crear categorias',
  format($$insert into supplier_categories(organization_id, name) values (%L,'Otra')$$, :'org_c'));
select t_ok('Consulta no puede quitar requisitos',
  t_rows(format($$delete from document_requirements where id=%L$$, :'req_cif')) = 0);
select t_raises('Consulta no puede aceptar documentos', format($$select review_document(%L,'accepted')$$, :'doc1'));

-- ---------- Revision y estados ----------
select t_as(:'R','r@cliente.es');
update documents set expiry_date = current_date + 90 where id=:'doc1';
select t_ok('Revisor puede corregir la fecha de caducidad', (select expiry_date from documents where id=:'doc1') = current_date + 90);
select review_document(:'doc1','accepted');
select t_ok('Aceptado y con mas de 30 dias: vigente',
  (select compliance_status='valid' and days_to_expiry=90 from requirement_compliance where requirement_id=:'req_ss'));
select t_ok('Revision guardada en el historial con el revisor',
  exists (select 1 from document_reviews where document_id=:'doc1' and reviewer_id=:'R' and decision='accepted'));
select t_ok('Cambio de fechas registrado en el historial',
  exists (select 1 from activity_logs where entity_id=:'doc1' and action='documents.update'));

select t_as(:'A','a@cliente.es');
select gen_random_uuid() as doc2 \gset
insert into documents(id, organization_id, supplier_id, requirement_id, document_type_id, file_name, storage_path, expiry_date, uploaded_by)
values (:'doc2', :'org_c', :'sup1', :'req_cif', :'dt_cif', 'cif.pdf', :'org_c'||'/'||:'sup1'||'/'||:'doc2'||'/cif.pdf', null, :'A');
select review_document(:'doc2','accepted');
select t_ok('Documento sin caducidad aceptado: vigente', (select compliance_status from requirement_compliance where requirement_id=:'req_cif')='valid');
select t_ok('Todos los obligatorios vigentes: proveedor al dia',
  (select overall_status='compliant' and valid_count=2 and next_expiry_date=current_date+90 from supplier_compliance where supplier_id=:'sup1'));
select t_ok('Un requisito opcional que falta no cuenta',
  (select compliance_status from requirement_compliance where requirement_id=:'req_rc')='missing');

update documents set expiry_date = current_date + 10 where id=:'doc1';
select t_ok('Caduca en 10 dias: por caducar', (select compliance_status from requirement_compliance where requirement_id=:'req_ss')='expiring');
select t_ok('Proveedor con algo por caducar: aviso', (select overall_status from supplier_compliance where supplier_id=:'sup1')='expiring');
update documents set issue_date = current_date - 60, expiry_date = current_date - 1 where id=:'doc1';
select t_ok('Caducado ayer: caducado', (select compliance_status from requirement_compliance where requirement_id=:'req_ss')='expired');
select t_ok('Proveedor con algo caducado: no esta al dia',
  (select overall_status='not_compliant' and expired_count=1 from supplier_compliance where supplier_id=:'sup1'));

-- Renovacion: llega uno nuevo, queda pendiente; al aceptarlo vuelve a estar vigente.
select gen_random_uuid() as doc3 \gset
insert into documents(id, organization_id, supplier_id, requirement_id, document_type_id, file_name, storage_path, expiry_date, uploaded_by)
values (:'doc3', :'org_c', :'sup1', :'req_ss', :'dt_ss', 'ss2.pdf', :'org_c'||'/'||:'sup1'||'/'||:'doc3'||'/ss2.pdf', current_date + 200, :'A');
select t_ok('Renovacion subida: pendiente de revisar', (select compliance_status from requirement_compliance where requirement_id=:'req_ss')='pending_review');
select t_raises('Un rechazo sin comentario no se admite', format($$select review_document(%L,'rejected')$$, :'doc3'));
select review_document(:'doc3','rejected','Falta la firma');
select t_ok('Renovacion rechazada con el anterior caducado: caducado',
  (select compliance_status from requirement_compliance where requirement_id=:'req_ss')='expired');
select gen_random_uuid() as doc4 \gset
insert into documents(id, organization_id, supplier_id, requirement_id, document_type_id, file_name, storage_path, expiry_date, uploaded_by)
values (:'doc4', :'org_c', :'sup1', :'req_ss', :'dt_ss', 'ss3.pdf', :'org_c'||'/'||:'sup1'||'/'||:'doc4'||'/ss3.pdf', current_date + 200, :'A');
select review_document(:'doc4','accepted');
select t_ok('Renovacion aceptada: vigente con la nueva fecha',
  (select compliance_status='valid' and current_document_id=:'doc4' and current_expiry_date=current_date+200
   from requirement_compliance where requirement_id=:'req_ss'));
select t_ok('El historial conserva todas las versiones', (select count(*) from documents where requirement_id=:'req_ss')=3);

-- Un proveedor nuevo con un solo documento rechazado
insert into suppliers(organization_id, name, category_id) values (:'org_c','Mantenimientos Luz SL', :'cat_m') returning id as sup2 \gset
select id as req_aeat from document_requirements where supplier_id=:'sup2' and document_type_id=:'dt_aeat' \gset
select gen_random_uuid() as doc5 \gset
insert into documents(id, organization_id, supplier_id, requirement_id, document_type_id, file_name, storage_path, uploaded_by)
values (:'doc5', :'org_c', :'sup2', :'req_aeat', :'dt_aeat', 'aeat.pdf', :'org_c'||'/'||:'sup2'||'/'||:'doc5'||'/aeat.pdf', :'A');
select review_document(:'doc5','rejected','Es de otro ano');
select t_ok('Unico documento rechazado: rechazado',
  (select compliance_status from requirement_compliance where requirement_id=:'req_aeat')='rejected');

-- ---------- Cambios en categorias ----------
-- Anadir un documento a una categoria lo pide a todos sus proveedores.
insert into category_document_types(organization_id, category_id, document_type_id) values (:'org_c', :'cat_m', :'dt_own');
select t_ok('Nuevo documento en la categoria: se pide a sus proveedores',
  exists (select 1 from document_requirements where supplier_id=:'sup2' and document_type_id=:'dt_own' and category_id=:'cat_m'));
update category_document_types set is_mandatory=false where category_id=:'cat_m' and document_type_id=:'dt_own';
select t_ok('Pasar a opcional en la categoria se aplica a sus proveedores',
  (select not is_mandatory from document_requirements where supplier_id=:'sup2' and document_type_id=:'dt_own'));
delete from category_document_types where category_id=:'cat_m' and document_type_id=:'dt_own';
select t_ok('Quitar un documento de la categoria lo deja de pedir si no habia nada subido',
  not exists (select 1 from document_requirements where supplier_id=:'sup2' and document_type_id=:'dt_own'));

-- Cambiar de categoria: lo que ya tiene documentos se conserva como opcional.
update suppliers set category_id=:'cat_m' where id=:'sup1';
select t_ok('Cambio de categoria: se anaden los documentos de la nueva',
  exists (select 1 from document_requirements where supplier_id=:'sup1' and document_type_id=:'dt_aeat' and category_id=:'cat_m'));
select t_ok('Cambio de categoria: lo pendiente de la antigua se quita',
  not exists (select 1 from document_requirements where id=:'req_rc'));
select t_ok('Cambio de categoria: lo que tiene documentos se conserva como opcional',
  (select not is_mandatory and category_id is null from document_requirements where id=:'req_ss'));
select t_ok('Cambio de categoria: el requisito anadido a mano se mantiene', exists (select 1 from document_requirements where id=:'req_cif'));

-- Quitar un requisito a mano: los documentos se conservan.
delete from document_requirements where id=:'req_cif';
select t_ok('Quitar un requisito conserva sus documentos', exists (select 1 from documents where id=:'doc2' and requirement_id is null));

-- Borrar una categoria: los proveedores se quedan sin categoria, los requisitos se mantienen.
delete from supplier_categories where id=:'cat_l';
select t_ok('Borrar una categoria no borra proveedores', exists (select 1 from suppliers where id=:'sup0'));

-- ---------- Partner ----------
select t_as(:'A','a@cliente.es');
select set_partner_permissions(:'rel', true, false, false, false, false);
select t_as(:'P','p@prl.es');
select t_ok('Partner con consulta ve el cumplimiento del cliente',
  (select count(*) from supplier_compliance where organization_id=:'org_c') = 3);
select t_raises('Partner con consulta no puede subir documentos',
  format($$insert into documents(id, organization_id, supplier_id, requirement_id, document_type_id, file_name, storage_path, uploaded_by)
           values ('00000000-0000-0000-0000-0000000000f6',%L,%L,%L,%L,'x.pdf',%L,%L)$$,
         :'org_c', :'sup2', :'req_aeat', :'dt_aeat', :'org_c'||'/'||:'sup2'||'/00000000-0000-0000-0000-0000000000f6/x.pdf', :'P'));
select t_as(:'A','a@cliente.es');
select set_partner_permissions(:'rel', true, true, true, true, false);
select t_as(:'P','p@prl.es');
insert into documents(id, organization_id, supplier_id, requirement_id, document_type_id, file_name, storage_path, uploaded_by)
values ('00000000-0000-0000-0000-0000000000f5', :'org_c', :'sup2', :'req_aeat', :'dt_aeat', 'aeat2.pdf',
        :'org_c'||'/'||:'sup2'||'/00000000-0000-0000-0000-0000000000f5/aeat2.pdf', :'P');
select review_document('00000000-0000-0000-0000-0000000000f5','accepted');
select t_ok('Partner autorizado sube y revisa documentos del cliente',
  (select compliance_status from requirement_compliance where requirement_id=:'req_aeat')='valid');
select t_as(:'A','a@cliente.es');
select revoke_partner(:'rel');
select t_as(:'P','p@prl.es');
select t_ok('Partner revocado deja de ver el cumplimiento del cliente',
  not exists (select 1 from supplier_compliance where organization_id=:'org_c')
  and not exists (select 1 from requirement_compliance where organization_id=:'org_c'));

-- ---------- Permisos generales ----------
reset role;
select t_ok('Visitantes sin sesion no tienen acceso a las tablas y vistas nuevas',
  not has_table_privilege('anon','public.supplier_categories','select')
  and not has_table_privilege('anon','public.category_document_types','select')
  and not has_table_privilege('anon','public.requirement_compliance','select')
  and not has_table_privilege('anon','public.supplier_compliance','select'));
select t_ok('Seguridad por filas activada en todas las tablas',
  not exists (select 1 from pg_tables where schemaname='public' and tablename <> 't_results' and not rowsecurity));
select t_ok('Las vistas respetan los permisos de quien consulta',
  (select bool_and(coalesce(reloptions::text like '%security_invoker=true%', false)) from pg_class
   where relname in ('requirement_compliance','supplier_compliance')));
select t_ok('Usuarios solo ejecutan las funciones internas que usan las politicas',
  (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname = 'private' and has_function_privilege('authenticated', p.oid, 'execute'))
  = array['has_cap','is_supplier_user','my_supplier_ids','norm_tax_id','orgs_with','role_allows','try_uuid']);

\o
select n, case when ok then 'OK  ' else 'FAIL' end as res, label, left(detail,70) as detalle from t_results order by n;
select count(*) filter (where ok) as pasan, count(*) filter (where not ok) as fallan from t_results;
