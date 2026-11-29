-- Pruebas de la migracion 002 (funciones para la aplicacion web).
-- Se ejecuta sobre una base limpia: stub + migraciones 001 y 002.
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
 ('00000000-0000-0000-0000-000000000010','jefa@nueva.es');

\set A '00000000-0000-0000-0000-00000000000a'
\set B '00000000-0000-0000-0000-00000000000b'
\set P '00000000-0000-0000-0000-00000000000c'
\set PV '00000000-0000-0000-0000-00000000000e'
\set D '00000000-0000-0000-0000-00000000000d'
\set J '00000000-0000-0000-0000-000000000010'

set role authenticated;

-- Alta de organizacion
select t_as(:'A','a@cliente.es');
select create_organization('  Cliente SA  ','ES','a-1111 1111') as org_c \gset
select t_ok('CIF normalizado al dar de alta', (select tax_id from organizations where id=:'org_c')='A11111111');
select t_ok('Nombre sin espacios sobrantes', (select name from organizations where id=:'org_c')='Cliente SA');
select t_raises('Nombre demasiado corto rechazado', $$select create_organization('x')$$);
select t_raises('CIF demasiado corto rechazado', $$select create_organization('Empresa','ES','A1')$$);
select t_as(:'D','d@otra.es');
select t_raises('CIF duplicado rechazado aunque se escriba distinto', $$select create_organization('Copia SA','ES','a11111111')$$);
select t_ok('El alta fallida no deja organizacion a medias', (select count(*) from my_organizations())=0);
select create_organization('Otra SL','ES','D44444444') as org_d \gset
select t_ok('Anonimo no puede ejecutar ninguna funcion de la app', not (
  has_function_privilege('anon','public.create_organization(text,char,text,boolean)','execute')
  or has_function_privilege('anon','public.my_organizations()','execute')
  or has_function_privilege('anon','public.list_members(uuid)','execute')
  or has_function_privilege('anon','public.list_partner_relationships(uuid)','execute')
  or has_function_privilege('anon','public.invitation_preview(text)','execute')
  or has_function_privilege('anon','public.request_client_access(uuid,text,jsonb)','execute')));
select t_ok('Ninguna funcion interna (private) es ejecutable por anon',
  not exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace
              where s.nspname = 'private' and has_function_privilege('anon', p.oid, 'execute')));
select t_ok('Usuarios solo ejecutan las funciones internas que usan las politicas',
  (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname = 'private' and has_function_privilege('authenticated', p.oid, 'execute'))
  = array['has_cap','is_supplier_user','my_supplier_ids','norm_tax_id','orgs_with','role_allows','try_uuid']);
select t_as(:'A','a@cliente.es');
update organizations set tax_id = ' a 11111111 ' where id=:'org_c';
select t_ok('Editar el CIF lo vuelve a normalizar', (select tax_id from organizations where id=:'org_c')='A11111111');
select t_raises('No se puede cambiar el CIF al de otra empresa', format($$update organizations set tax_id='D44444444' where id=%L$$, :'org_c'));

-- Selector
select t_ok('Selector: A ve solo su organizacion', (select count(*) from my_organizations())=1);
select t_ok('Selector: A es owner con todas las capacidades',
  (select role='owner' and access='member' and caps @> array['member','admin','read','manage','suppliers','review','reports']
   from my_organizations() where organization_id=:'org_c'));
select token as tok_b from invite_member(:'org_c','b@cliente.es','reviewer') \gset
select t_as(:'B','b@cliente.es');
select t_ok('Vista previa de invitacion: valida y del mismo email',
  (select organization_name='Cliente SA' and role='reviewer' and valid and email_matches from invitation_preview(:'tok_b')));
select t_as(:'D','d@otra.es');
select t_ok('Vista previa con otro usuario: email no coincide', (select not email_matches from invitation_preview(:'tok_b')));
select t_ok('Vista previa con token falso: sin datos', not exists(select 1 from invitation_preview('falso')));
select t_as(:'B','b@cliente.es');
select accept_member_invitation(:'tok_b');
select t_ok('Vista previa tras aceptar: ya no es valida', (select not valid from invitation_preview(:'tok_b')));
select t_ok('Selector: reviewer sin admin ni manage',
  (select caps @> array['member','read','review','reports'] and not caps && array['admin','manage','suppliers']
   from my_organizations() where organization_id=:'org_c'));

-- Equipo
select t_ok('Equipo: B ve a los dos miembros con email',
  (select count(*) from list_members(:'org_c') where email in ('a@cliente.es','b@cliente.es'))=2);
select t_ok('Equipo: is_me marca al usuario actual', (select is_me from list_members(:'org_c') where email='b@cliente.es'));
select t_as(:'D','d@otra.es');
select t_raises('Equipo: D no ve el equipo de Cliente', format($$select * from list_members(%L)$$, :'org_c'));

-- Partner
select t_as(:'P','p@prl.es');
select create_organization('Prevencion PRL SL','ES','P33333333', true) as org_p \gset
select token as tok_pv from invite_member(:'org_p','pv@prl.es','viewer') \gset
select t_as(:'PV','pv@prl.es');
select accept_member_invitation(:'tok_pv');
select t_as(:'P','p@prl.es');
select t_ok('Partner no puede pedirse acceso a si mismo', request_client_access(:'org_p','P33333333') is null);
select request_client_access(:'org_p',' a-11111111 ') as rel \gset
select t_ok('Solicitud por CIF escrito distinto llega al cliente', :'rel' <> '');
select t_ok('Selector: solicitud pendiente no da entrada al cliente',
  not exists(select 1 from my_organizations() where organization_id=:'org_c'));
select t_ok('Partner ve su solicitud con el nombre del cliente',
  (select side='partner' and other_name='Cliente SA' and status='pending' from list_partner_relationships(:'org_p') where id=:'rel'));

select t_as(:'A','a@cliente.es');
select t_ok('Cliente ve quien le pide acceso',
  (select side='client' and other_name='Prevencion PRL SL' and status='pending'
     and (requested_permissions->>'can_view_documents')::boolean
   from list_partner_relationships(:'org_c') where id=:'rel'));
select t_ok('Cliente sigue sin ver la ficha completa del partner', not exists(select 1 from organizations where id=:'org_p'));
select t_as(:'D','d@otra.es');
select t_raises('Terceros no ven relaciones ajenas', format($$select * from list_partner_relationships(%L)$$, :'org_c'));

select t_as(:'A','a@cliente.es');
select set_partner_permissions(:'rel', true, true, false, false, false);
select t_as(:'P','p@prl.es');
select t_ok('Selector: tras aprobar, el partner entra en el cliente',
  (select access='partner' and via_partner_name='Prevencion PRL SL' and caps @> array['read','review']
     and not caps && array['member','admin','manage','suppliers','reports']
   from my_organizations() where organization_id=:'org_c'));
select t_raises('Partner no ve el equipo del cliente', format($$select * from list_members(%L)$$, :'org_c'));
select t_as(:'PV','pv@prl.es');
select t_ok('Selector: viewer del partner entra con lectura pero sin revisar',
  (select caps @> array['read'] and not caps && array['review'] from my_organizations() where organization_id=:'org_c'));
select t_as(:'A','a@cliente.es');
select revoke_partner(:'rel');
select t_as(:'P','p@prl.es');
select t_ok('Selector: tras revocar, el partner sale del cliente',
  not exists(select 1 from my_organizations() where organization_id=:'org_c'));
select t_ok('Partner ve la relacion revocada', (select status='revoked' from list_partner_relationships(:'org_p') where id=:'rel'));

-- Espacio de cliente creado por el partner
select client_org_id as org_n, owner_invitation_token as tok_n
  from create_client_workspace(:'org_p','Nueva Cliente SL','n-77777777','jefa@nueva.es') \gset
select t_ok('Espacio nuevo: CIF normalizado', exists(select 1 from list_partner_relationships(:'org_p') where other_tax_id='N77777777'));
select t_raises('Espacio nuevo con CIF ya existente rechazado',
  format($$select * from create_client_workspace(%L,'Clon','A11111111','x@x.es')$$, :'org_p'));
select t_ok('Espacio nuevo: partner no entra hasta que el cliente lo autorice',
  not exists(select 1 from my_organizations() where organization_id=:'org_n'));
select t_as(:'J','jefa@nueva.es');
select t_ok('La futura owner ve la invitacion como owner',
  (select role='owner' and valid and email_matches from invitation_preview(:'tok_n')));
select accept_member_invitation(:'tok_n');
select t_ok('La owner ve la solicitud pendiente del partner',
  (select status='pending' and other_name='Prevencion PRL SL' from list_partner_relationships(:'org_n')));
select set_partner_permissions((select id from list_partner_relationships(:'org_n')), true, false, false, false, false);
select t_as(:'P','p@prl.es');
select t_ok('Partner entra en el espacio nuevo tras la autorizacion',
  exists(select 1 from my_organizations() where organization_id=:'org_n' and access='partner'));
select t_ok('Partner ve dos espacios: el suyo y el del cliente', (select count(*) from my_organizations())=2);

reset role;
\o
select n, case when ok then 'OK  ' else 'FAIL' end as res, label, left(detail,70) as detalle from t_results order by n;
select count(*) filter (where ok) as pasan, count(*) filter (where not ok) as fallan from t_results;
