# ClearVendor

> Antes llamado VendorFlow (renombrado el 29-11-2026).

Gestión documental de contratistas y proveedores (CAE / PRL), con canal partner
multiempresa: un servicio de prevención puede gestionar a varios clientes, pero
cada cliente tiene su espacio independiente y decide qué permisos le da.

**Tecnología:** Next.js 15 (App Router) · Supabase (Postgres, Auth, Storage) · Stripe y n8n más adelante.

## Qué incluye la primera entrega

- Acceso por email con enlace mágico (sin contraseñas).
- Alta de organización en un solo paso seguro (`create_organization` crea la
  organización, su propietario y la prueba gratuita en la misma transacción).
- Selector de organización: mis organizaciones y los clientes que gestiono como partner.
- Equipo: invitar por enlace, roles (Propietario, Administrador, Gestor, Revisor, Consulta), desactivar.
- Partners PRL: el partner pide acceso por CIF o crea el espacio de un cliente nuevo;
  el cliente aprueba eligiendo permisos, los cambia o los revoca al instante.
- Permisos calculados siempre en la base de datos (RLS + funciones). La interfaz
  solo oculta botones; aunque alguien llame a la API directamente, la base de datos lo bloquea.

## Qué incluye la fase 2 (proveedores y documentación)

- **Proveedores**: alta, edición y archivo; CIF normalizado y único dentro de cada organización.
- **Documentos requeridos**: categorías de proveedor (p. ej. «Limpieza») con los documentos que pide
  cada una. Al asignar la categoría se crean los requisitos del proveedor; al cambiarla se ajustan
  (lo ya entregado se conserva). También se puede pedir un documento suelto a un proveedor.
- **Catálogo** de 10 tipos de documento habituales en España (Seguridad Social, AEAT art. 43, RNT,
  RC, modalidad preventiva, evaluación de riesgos, REA, CIF, alta censal, encargo RGPD) y tipos propios.
- **Subida de archivos** (PDF/JPG/PNG, 10 MB) directamente del navegador a Storage en
  `org/proveedor/documento/archivo`; las políticas de Storage deciden quién puede subir y leer.
  Se abren con un enlace firmado de 1 minuto.
- **Fechas**: emisión y caducidad; si solo se indica la emisión, la caducidad se calcula con la
  validez habitual del tipo. Revisión: aceptar o rechazar (con motivo).
- **Estado** calculado en la base de datos (vistas `requirement_compliance` y `supplier_compliance`):
  vigente, por caducar (30 días), caducado, pendiente de revisar, rechazado, falta; y por proveedor:
  al día, por caducar, no al día, sin documentos pedidos.
- **Panel**: contadores por estado, qué falta y qué caduca en los próximos 30 días.

Preparado para la fase 3 (recordatorios y portal del proveedor): `requirement_compliance` ya dice
qué falta y qué caduca; `notifications.dedupe_key`, `supplier_invitations` y `supplier_users` existen.

## Estructura

```
supabase/migrations/   Migraciones SQL (aplicar en orden)
supabase/tests/        Pruebas de aislamiento entre empresas (PostgreSQL)
src/app/               Pantallas (login, alta, panel, equipo, partners, invitaciones)
src/server/            Acciones del servidor (llaman a las funciones RPC)
src/lib/               Sesión de Supabase, permisos, utilidades
```

## Puesta en marcha con Supabase (clearvendor-dev)

1. En https://supabase.com crea un proyecto llamado `clearvendor-dev`, región
   **Europa (Frankfurt, eu-central-1)** o **Irlanda (eu-west-1)**.
2. **SQL Editor** → *New query* → pega entero `supabase/instalar/instalar_en_supabase.sql`
   y pulsa **Run**. Instala todas las migraciones en una transacción (todo o nada).
   Si Supabase avisa de que la consulta tiene operaciones potencialmente destructivas,
   confirma: son los permisos que cierran el acceso.
3. **SQL Editor** → *New query* → pega `supabase/verificacion/verificar_en_supabase.sql`
   y pulsa **Run**. La primera fila debe decir **TODO OK**. Crea datos de prueba,
   comprueba el aislamiento entre empresas (también en Storage) y lo deshace todo.

   No ejecutes nada de `supabase/tests/` en Supabase: el fichero `000_stub…` solo
   simula Supabase para las pruebas locales.
4. **Authentication → URL Configuration**:
   - Site URL: `http://localhost:3000` (y más adelante la dirección real).
   - Redirect URLs: `http://localhost:3000/auth/callback` (y la de producción).
5. **Project Settings → API**: copia `Project URL` y la clave `anon public` en
   un fichero `.env.local` (usa `.env.example` como plantilla).
   **La clave `service_role` no se usa en esta aplicación y no debe compartirse.**

### Actualizar un Supabase ya instalado

Cada migración nueva genera `supabase/instalar/actualizar_NNN_*.sql`. Pega solo las que falten,
en orden, en **SQL Editor** y pulsa **Run**; después ejecuta otra vez la verificación (debe decir
**TODO OK**). Hazlo **antes** de fusionar en `main`, porque Vercel publica la app al fusionar.

## Desarrollo

```bash
npm install
cp .env.example .env.local   # y rellena los valores
npm run dev                  # http://localhost:3000
```

## Pruebas

```bash
npm run typecheck && npm run lint && npm test   # aplicación
npm run test:db                                  # base de datos (necesita PostgreSQL 15+)
```

`test:db` crea una base limpia por cada fichero de pruebas, simula lo mínimo de
Supabase, aplica todas las migraciones y comprueba que ninguna empresa puede ver
o tocar datos de otra. GitHub Actions lo ejecuta en cada cambio.

## Pendiente (siguientes entregas)

- Fase 3: recordatorios por email, avisos de caducidad y portal del proveedor sin cuenta.
- Centros de trabajo en la interfaz (el modelo ya los tiene) y trabajadores.
- Envío automático de los emails de invitación (hoy se copia el enlace).
- `member_site_scopes` (responsable de centro limitado a sus centros), plantillas de requisitos, avisos con pg_cron.
- Stripe (suscripciones) y n8n (automatizaciones).
- Comprobar en `clearvendor-dev` las políticas de Storage y Auth reales.
