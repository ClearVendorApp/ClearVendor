import Link from "next/link";
import { requireActiveOrg } from "@/lib/orgs";
import { CAP_LABEL, ROLE_HELP, ROLE_LABEL } from "@/lib/labels";
import type { Cap } from "@/lib/types";

const CAP_ORDER: Cap[] = ["read", "suppliers", "manage", "review", "reports", "member", "admin"];

export default async function PanelHome() {
  const { active, orgs } = await requireActiveOrg();
  const managedClients = orgs.filter(
    (o) => o.access === "partner" && o.via_partner_org_id === active.organization_id,
  );

  return (
    <>
      <h1>{active.name}</h1>
      <p className="muted">
        CIF/NIF {active.tax_id ?? "—"}
        {active.is_partner && " · Partner PRL"}
      </p>

      <div className="grid">
        <section className="card">
          <h2>Tu acceso</h2>
          {active.access === "member" ? (
            <p>
              Eres <strong>{ROLE_LABEL[active.role]}</strong>. {ROLE_HELP[active.role]}
            </p>
          ) : (
            <p>
              Entras como partner a través de <strong>{active.via_partner_name}</strong>, con tu rol de{" "}
              {ROLE_LABEL[active.role].toLowerCase()} en esa organización.
            </p>
          )}
          <h3>Qué puedes hacer aquí</h3>
          <ul className="caps">
            {CAP_ORDER.filter((c) => active.caps.includes(c)).map((c) => (
              <li key={c}>{CAP_LABEL[c]}</li>
            ))}
          </ul>
        </section>

        {active.access === "member" && active.caps.includes("admin") && (
          <section className="card">
            <h2>Siguientes pasos</h2>
            <ul className="caps">
              <li>
                <Link href="/panel/equipo">Invita a tu equipo</Link> y asígnale un rol.
              </li>
              {active.is_partner ? (
                <li>
                  <Link href="/panel/partners">Conecta con tus clientes</Link>: pide acceso o crea su espacio.
                </li>
              ) : (
                <li>
                  Si trabajas con un servicio de prevención, revisa sus solicitudes en{" "}
                  <Link href="/panel/partners">Partners</Link>.
                </li>
              )}
            </ul>
            <p className="muted small">Contratistas, centros y documentos llegan en la próxima entrega.</p>
          </section>
        )}

        {active.is_partner && active.access === "member" && (
          <section className="card">
            <h2>Clientes con acceso activo</h2>
            {managedClients.length === 0 ? (
              <p className="muted">Todavía ningún cliente te ha dado acceso.</p>
            ) : (
              <ul className="caps">
                {managedClients.map((c) => (
                  <li key={c.organization_id}>{c.name}</li>
                ))}
              </ul>
            )}
            <p className="muted small">Para entrar en un cliente, elígelo en el selector de arriba.</p>
          </section>
        )}
      </div>
    </>
  );
}
