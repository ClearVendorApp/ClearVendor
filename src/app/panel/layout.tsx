import Link from "next/link";
import { requireActiveOrg } from "@/lib/orgs";
import { can } from "@/lib/active-org";
import { switchOrganization } from "@/server/org-actions";

export default async function PanelLayout({ children }: { children: React.ReactNode }) {
  const { orgs, active, user } = await requireActiveOrg();
  const own = orgs.filter((o) => o.access === "member");
  const clients = orgs.filter((o) => o.access === "partner");

  return (
    <>
      <header className="topbar">
        <div className="topbar-inner">
          <Link href="/panel" className="brand">
            ClearVendor
          </Link>
          <form action={switchOrganization} className="row">
            <label className="sr-only" htmlFor="org-switch">
              Organización
            </label>
            <select id="org-switch" name="organization_id" defaultValue={active.organization_id}>
              {own.length > 0 && (
                <optgroup label="Mis organizaciones">
                  {own.map((o) => (
                    <option key={o.organization_id} value={o.organization_id}>
                      {o.name}
                    </option>
                  ))}
                </optgroup>
              )}
              {clients.length > 0 && (
                <optgroup label="Clientes que gestiono como partner">
                  {clients.map((o) => (
                    <option key={o.organization_id} value={o.organization_id}>
                      {o.name}
                    </option>
                  ))}
                </optgroup>
              )}
            </select>
            <button type="submit" className="btn btn-secondary">
              Cambiar
            </button>
          </form>
          <nav className="nav" aria-label="Secciones">
            <Link href="/panel">Inicio</Link>
            {can(active, "read") && <Link href="/panel/proveedores">Proveedores</Link>}
            {can(active, "read") && <Link href="/panel/documentos-requeridos">Documentos requeridos</Link>}
            {can(active, "member") && <Link href="/panel/equipo">Equipo</Link>}
            {can(active, "member") && <Link href="/panel/partners">Partners</Link>}
          </nav>
          <span className="spacer" />
          <Link href="/nueva-organizacion" className="small">
            + Nueva organización
          </Link>
          <form action="/salir" method="post">
            <button type="submit" className="link-btn small" title={user.email ?? ""}>
              Salir
            </button>
          </form>
        </div>
      </header>
      {active.access === "partner" && (
        <div className="container" style={{ paddingBottom: 0 }}>
          <div className="notice notice-warn">
            <p>
              Estás en el espacio de <strong>{active.name}</strong> como partner ({active.via_partner_name}). Solo
              puedes hacer lo que este cliente te ha autorizado.
            </p>
          </div>
        </div>
      )}
      <main className="container">{children}</main>
    </>
  );
}
