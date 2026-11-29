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
create function public.t_as(uid uuid, email text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', uid::text, false),
         set_config('request.jwt.claims', json_build_object('sub', uid, 'email', email)::text, false);
$$;
grant execute on function public.t_ok(text,boolean,text), public.t_raises(text,text), public.t_as(uuid,text) to authenticated;

insert into auth.users values
 ('00000000-0000-0000-0000-00000000000a','a@cliente.es'),
 ('00000000-0000-0000-0000-00000000000b','b@cliente.es'),
 ('00000000-0000-0000-0000-00000000000c','p@prl.es'),
 ('00000000-0000-0000-0000-00000000000e','pv@prl.es'),
 ('00000000-0000-0000-0000-00000000000d','d@otra.es'),
 ('00000000-0000-0000-0000-00000000000f','s@contrata.es');
insert into public.document_types(id, name, is_global, default_validity_months)
values ('11111111-0000-0000-0000-000000000001','Certificado AEAT contratistas', true, 12);

\set A '00000000-0000-0000-0000-00000000000a'
\set B '00000000-0000-0000-0000-00000000000b'
\set P '00000000-0000-0000-0000-00000000000c'
\set PV '00000000-0000-0000-0000-00000000000e'
\set D '00000000-0000-0000-0000-00000000000d'
\set S '00000000-0000-0000-0000-00000000000f'

set role authenticated;

-- Altas
select t_as(:'A','a@cliente.es');
select create_organization('Cliente SA','ES','A11111111') as org_c \gset
select t_ok('A ve su organizacion recien creada', exists(select 1 from organizations where id = :'org_c'));
select t_ok('A es owner', exists(select 1 from organization_members where organization_id=:'org_c' and user_id=:'A' and role='owner'));
update organizations set name='Cliente S.A.' where id=:'org_c';
select t_ok('A puede renombrar su organizacion (bug 3 corregido)', (select name from organizations where id=:'org_c')='Cliente S.A.');
select t_raises('A no puede marcarse como partner por la API', $$update organizations set is_partner = true$$);
select t_raises('Alta directa de organizacion bloqueada (solo RPC)', $$insert into organizations(name, created_by) values ('x', auth.uid())$$);

select t_as(:'D','d@otra.es');
select create_organization('Otra SL','ES','D44444444') as org_d \gset
select t_as(:'P','p@prl.es');
select create_organization('Prevencion PRL SL','ES','P33333333', true) as org_p \gset

-- Equipo
select t_as(:'A','a@cliente.es');
select token as tok_b from invite_member(:'org_c','b@cliente.es','reviewer') \gset
select t_as(:'B','b@cliente.es');
select accept_member_invitation(:'tok_b');
select t_ok('B entra como reviewer', exists(select 1 from organization_members where organization_id=:'org_c' and user_id=:'B' and role='reviewer'));
select t_raises('B (reviewer) no puede crear centros', format($$insert into sites(organization_id,name) values (%L,'x')$$, :'org_c'));
select t_raises('B no puede cambiarse el rol', format($$select set_member_role(%L, %L, 'owner')$$, :'org_c', :'B'));

select t_as(:'P','p@prl.es');
select token as tok_pv from invite_member(:'org_p','pv@prl.es','viewer') \gset
select t_as(:'PV','pv@prl.es');
select accept_member_invitation(:'tok_pv');
select t_as(:'D','d@otra.es');
select t_raises('Invitacion ya usada no sirve dos veces', format($$select accept_member_invitation(%L)$$, :'tok_pv'));

-- Datos del cliente
select t_as(:'A','a@cliente.es');
insert into sites(organization_id,name) values (:'org_c','Planta Bilbao') returning id as site_c \gset
insert into suppliers(organization_id,name,tax_id) values (:'org_c','Montajes Norte SL','B55555555') returning id as sup1 \gset
insert into suppliers(organization_id,name,tax_id) values (:'org_c','Limpiezas Sur SL','B66666666') returning id as sup2 \gset
insert into supplier_sites values (:'org_c', :'sup1', :'site_c');
insert into document_requirements(organization_id,supplier_id,site_id,document_type_id) values (:'org_c',:'sup1',:'site_c','11111111-0000-0000-0000-000000000001') returning id as req1 \gset
select t_ok('A ve el tipo documental global', exists(select 1 from document_types where is_global));

-- Ataques de la 1.0
select t_as(:'D','d@otra.es');
select t_raises('Bug 2: D no puede anadirse como owner de Cliente', format($$insert into organization_members(organization_id,user_id,role) values (%L,%L,'owner')$$, :'org_c', :'D'));
select t_raises('Bug 1: D no puede autoconcederse relacion partner', format($$insert into partner_relationships(partner_org_id,client_org_id,status,can_view_documents) values (%L,%L,'active',true)$$, :'org_d', :'org_c'));
select t_ok('D no ve centros de Cliente', not exists(select 1 from sites where organization_id=:'org_c'));
select t_ok('D no ve contratistas de Cliente', not exists(select 1 from suppliers where organization_id=:'org_c'));
select t_ok('D no ve la organizacion Cliente', not exists(select 1 from organizations where id=:'org_c'));
select t_raises('D (no partner) no puede solicitar acceso', format($$select request_client_access(%L,'A11111111')$$, :'org_d'));

-- Partner
select t_as(:'P','p@prl.es');
select request_client_access(:'org_p','A11111111') as rel \gset
select t_ok('Solicitud del partner queda pendiente y sin permisos', exists(select 1 from partner_relationships where id=:'rel' and status='pending' and not can_view_documents));
select t_ok('Partner pendiente no ve datos del cliente', not exists(select 1 from suppliers where organization_id=:'org_c'));
select t_raises('Partner no puede activarse por UPDATE (bug 6)', format($$update partner_relationships set status='active', can_view_documents=true where id=%L$$, :'rel'));
select t_raises('Partner no puede concederse permisos por RPC', format($$select set_partner_permissions(%L,true,true,true,true,true)$$, :'rel'));

select t_as(:'B','b@cliente.es');
select t_raises('Reviewer del cliente no puede aprobar partners', format($$select set_partner_permissions(%L,true,false,false,false,false)$$, :'rel'));

select t_as(:'A','a@cliente.es');
select set_partner_permissions(:'rel', true, false, false, false, false);

select t_as(:'P','p@prl.es');
select t_ok('Partner con lectura ve contratistas del cliente', (select count(*) from suppliers where organization_id=:'org_c') = 2);
select t_ok('Partner no ve el equipo del cliente', not exists(select 1 from organization_members where organization_id=:'org_c'));
select t_ok('Partner no ve la suscripcion del cliente', not exists(select 1 from subscriptions where organization_id=:'org_c'));
select t_raises('Partner solo lectura no puede crear contratistas', format($$insert into suppliers(organization_id,name) values (%L,'x')$$, :'org_c'));
select t_ok('Partner no ve otras empresas no autorizadas (D)', not exists(select 1 from organizations where id=:'org_d'));

-- Contratista
select t_as(:'A','a@cliente.es');
select token as tok_s from invite_supplier_user(:'org_c', :'sup1', 's@contrata.es') \gset
select t_as(:'D','d@otra.es');
select t_raises('Otro email no puede usar la invitacion del contratista', format($$select accept_supplier_invitation(%L)$$, :'tok_s'));
select t_as(:'S','s@contrata.es');
select accept_supplier_invitation(:'tok_s');
select t_ok('Contratista ve su requisito', exists(select 1 from document_requirements where id=:'req1'));
select t_ok('Contratista ve el centro asignado', exists(select 1 from sites where id=:'site_c'));
select t_ok('Contratista no ve a otro contratista del cliente', not exists(select 1 from suppliers where id=:'sup2'));
select t_ok('Contratista no ve la organizacion cliente completa (equipo)', not exists(select 1 from organization_members where organization_id=:'org_c'));
select gen_random_uuid() as doc1 \gset
insert into documents(id,organization_id,supplier_id,requirement_id,document_type_id,file_name,storage_path,expiry_date,uploaded_by)
values (:'doc1',:'org_c',:'sup1',:'req1','11111111-0000-0000-0000-000000000001','aeat.pdf', :'org_c'||'/'||:'sup1'||'/'||:'doc1'||'/aeat.pdf', current_date + 200, :'S');
select t_ok('Contratista sube documento; requisito pasa a received', (select status::text from document_requirements where id=:'req1') = 'received');
select t_raises('Contratista no puede subir ya aceptado', format($$insert into documents(organization_id,supplier_id,document_type_id,file_name,storage_path,status,uploaded_by) values (%L,%L,'11111111-0000-0000-0000-000000000001','x','x','accepted',auth.uid())$$, :'org_c', :'sup1'));
update documents set status='accepted' where id=:'doc1';
select t_ok('Contratista no puede autoaceptar su documento (UPDATE sin efecto)', (select status::text from documents where id=:'doc1')='received');
select t_raises('Contratista no puede subir para otro contratista', format($$insert into documents(id,organization_id,supplier_id,document_type_id,file_name,storage_path,uploaded_by) select g,%L,%L,'11111111-0000-0000-0000-000000000001','x',%L||'/'||%L||'/'||g||'/x',auth.uid() from gen_random_uuid() g$$, :'org_c', :'sup2', :'org_c', :'sup2'));
select t_raises('Contratista no puede subir a otra organizacion', format($$insert into documents(id,organization_id,supplier_id,document_type_id,file_name,storage_path,uploaded_by) select g,%L,%L,'11111111-0000-0000-0000-000000000001','x',%L||'/'||%L||'/'||g||'/x',auth.uid() from gen_random_uuid() g$$, :'org_d', :'sup1', :'org_d', :'sup1'));
select t_raises('Contratista no puede revisar', format($$select review_document(%L,'accepted')$$, :'doc1'));

-- Storage
insert into storage.objects(bucket_id,name) values ('clearvendor-documents', :'org_c'||'/'||:'sup1'||'/'||:'doc1'||'/aeat.pdf');
select t_ok('Contratista sube el archivo a su carpeta', true);
select t_raises('Contratista no sube a carpeta de otro contratista', format($$insert into storage.objects(bucket_id,name) values ('clearvendor-documents', %L)$$, :'org_c'||'/'||:'sup2'||'/x/y.pdf'));
select t_raises('Contratista no sube con org cambiada en la ruta', format($$insert into storage.objects(bucket_id,name) values ('clearvendor-documents', %L)$$, :'org_d'||'/'||:'sup1'||'/x/y.pdf'));
select t_as(:'D','d@otra.es');
select t_ok('D no ve archivos de Cliente en Storage', not exists(select 1 from storage.objects));
select t_ok('D no ve documentos de Cliente', not exists(select 1 from documents));

-- Revision
select t_as(:'P','p@prl.es');
select t_raises('Partner sin permiso de revision no revisa', format($$select review_document(%L,'accepted')$$, :'doc1'));
select t_as(:'A','a@cliente.es');
select set_partner_permissions(:'rel', true, true, false, false, true);
select t_as(:'PV','pv@prl.es');
select t_ok('Viewer del partner ve documentos (lectura concedida)', exists(select 1 from documents where id=:'doc1'));
select t_raises('Viewer del partner NO revisa aunque la relacion lo permita (bug 5)', format($$select review_document(%L,'accepted')$$, :'doc1'));
select t_as(:'P','p@prl.es');
select t_raises('Rechazo sin comentario no permitido', format($$select review_document(%L,'rejected')$$, :'doc1'));
select review_document(:'doc1','accepted','OK');
select t_ok('Partner manager revisa: documento aceptado', (select status::text from documents where id=:'doc1')='accepted');
select t_ok('Requisito completado', (select status::text from document_requirements where id=:'req1')='completed');
select t_ok('La revision registra la organizacion partner', (select reviewer_org_id from document_reviews where document_id=:'doc1') = :'org_p');

-- Integridad entre organizaciones
insert into suppliers(organization_id,name) values (:'org_p','Proveedor propio del partner') returning id as sup_p \gset
select set_config('vf.t', '1', false);
select t_as(:'A','a@cliente.es');
select set_partner_permissions(:'rel', true, true, true, true, true);
select t_as(:'P','p@prl.es');
select t_raises('Partner no puede mezclar contratista de su org en el cliente', format($$insert into document_requirements(organization_id,supplier_id,document_type_id) values (%L,%L,'11111111-0000-0000-0000-000000000001')$$, :'org_c', :'sup_p'));
select t_as(:'A','a@cliente.es');
select t_raises('organization_id de un documento es inmutable', format($$update documents set organization_id=%L where id=%L$$, :'org_d', :'doc1'));

-- Vistas
select t_ok('Vista de vigencia: documento valido', (select validity from documents_overview where id=:'doc1')='valid');
select t_ok('Contratista apto en Planta Bilbao', (select is_compliant from supplier_site_compliance where supplier_id=:'sup1' and site_id=:'site_c'));
select t_ok('Historial registra permisos de partner', (select count(*) from activity_logs where organization_id=:'org_c' and entity_type='partner_relationships') >= 3);

-- Revocacion
select revoke_partner(:'rel');
select t_as(:'P','p@prl.es');
select t_ok('Revocacion: el partner deja de ver contratistas al instante', not exists(select 1 from suppliers where organization_id=:'org_c'));
select t_ok('Revocacion: el partner deja de ver documentos', not exists(select 1 from documents where organization_id=:'org_c'));
select t_ok('Revocacion: sin acceso a Storage del cliente', not exists(select 1 from storage.objects));
select t_ok('Partner sigue viendo la relacion revocada', exists(select 1 from partner_relationships where id=:'rel' and status='revoked'));

-- Ultimo owner
select t_as(:'A','a@cliente.es');
select t_raises('Owner no puede cambiar su propio rol', format($$select set_member_role(%L,%L,'viewer')$$, :'org_c', :'A'));
reset role;
select t_raises('Nunca sin owner (trigger)', format($$update organization_members set role='admin' where organization_id=%L and user_id=%L$$, :'org_c', :'A'));

-- Espacio creado por el partner
set role authenticated;
select t_as(:'P','p@prl.es');
select client_org_id as org_n, owner_invitation_token as tok_n from create_client_workspace(:'org_p','Nueva Cliente SL','N77777777','jefa@nueva.es') \gset
select t_ok('Partner no ve el espacio nuevo hasta que el cliente lo autorice', not exists(select 1 from organizations where id=:'org_n'));

reset role;
\o
select n, case when ok then 'OK  ' else 'FAIL' end as res, label, left(detail,70) as detalle from t_results order by n;
select count(*) filter (where ok) as pasan, count(*) filter (where not ok) as fallan from t_results;
