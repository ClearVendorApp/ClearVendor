import { redirect } from "next/navigation";
import { ActionForm } from "@/components/action-form";
import { requireActiveOrg } from "@/lib/orgs";
import { can } from "@/lib/active-org";
import { PARTNER_PERMISSIONS, STATUS_LABEL } from "@/lib/labels";
import { formatDate } from "@/lib/dates";
import {
  createClientWorkspace,
  endPartner,
  grantPartner,
  requestClientAccess,
} from "@/server/partner-actions";
import type { PartnerRelationship } from "@/lib/types";

function StatusBadge({ status }: { status: PartnerRelationship["status"] }) {
  const cls = status === "active" ? "badge badge-active" : status === "pending" ? "badge badge-pending" : "badge";
  return <span className={cls}>{STATUS_LABEL[status]}</span>;
}

function grantedList(r: PartnerRelationship) {
  const list = PARTNER_PERMISSIONS.filter((p) => r[p.key]).map((p) => p.label);
  return list.length ? list.join(", ") : "Ninguno";
}

function requestedList(r: PartnerRelationship) {
  const list = PARTNER_PERMISSIONS.filter((p) => r.requested_permissions?.[p.key]).map((p) => p.label);
  return list.length ? list.join(", ") : "Consultar";
}

function PermissionChecks({ defaults }: { defaults: Partial<Record<string, boolean>> }) {
  return (
    <fieldset className="form" style={{ border: 0, padding: 0, margin: 0 }}>
      {PARTNER_PERMISSIONS.map((p) => (
        <label key={p.key} className="check">
          <input type="checkbox" name={p.field} defaultChecked={!!defaults[p.key]} />
          <span>
            {p.label} <span className="muted small">· {p.help}</span>
          </span>
        </label>
      ))}
    </fieldset>
  );
}

const FLASH: Record<string, string> = {
  permisos: "Permisos guardados. El partner ya trabaja con ellos.",
  rechazado: "Solicitud rechazada.",
  revocado: "Acceso retirado. Desde este momento ya no hay acceso a los datos.",
};

export default async function PartnersPage({ searchParams }: { searchParams: Promise<{ hecho?: string }> }) {
  const { hecho } = await searchParams;
  const flash = hecho ? FLASH[hecho] : undefined;
  const { supabase, active } = await requireActiveOrg();
  if (!can(active, "member")) redirect("/panel");
  const isAdmin = can(active, "admin");

  const { data } = await supabase.rpc("list_partner_relationships", { p_org: active.organization_id });
  const rels = (data ?? []) as PartnerRelationship[];
  const asClient = rels.filter((r) => r.side === "client");
  const asPartner = rels.filter((r) => r.side === "partner");
  const pending = asClient.filter((r) => r.status === "pending");
  const current = asClient.filter((r) => r.status === "active");
  const past = asClient.filter((r) => r.status === "revoked" || r.status === "rejected");

  return (
    <>
      <h1>Partners</h1>
      <p className="muted">
        Servicios de prevención y asesorías PRL que trabajan con {active.name}. Solo ven lo que tú autorizas y puedes
        retirarles el acceso en cualquier momento.
      </p>
      {flash && (
        <div className="notice notice-ok" role="status" style={{ marginBottom: 16 }}>
          <p>{flash}</p>
        </div>
      )}
      {!isAdmin && (
        <div className="notice notice-warn" style={{ marginBottom: 16 }}>
          <p>Solo los propietarios y administradores pueden aprobar o revocar partners.</p>
        </div>
      )}

      <section className="card">
        <h2>Solicitudes pendientes</h2>
        {pending.length === 0 ? (
          <p className="muted">No hay solicitudes pendientes.</p>
        ) : (
          <ul className="list">
            {pending.map((r) => (
              <li key={r.id}>
                <div className="row">
                  <strong>{r.other_name}</strong>
                  <span className="muted small">CIF/NIF {r.other_tax_id ?? "—"}</span>
                  <StatusBadge status={r.status} />
                </div>
                <p className="muted small">
                  Solicitado el {formatDate(r.requested_at)}. Pide: {requestedList(r)}.
                </p>
                {isAdmin && (
                  <>
                    <ActionForm action={grantPartner.bind(null, r.id)} submitLabel="Aprobar con estos permisos">
                      <PermissionChecks defaults={r.requested_permissions ?? {}} />
                    </ActionForm>
                    <div style={{ marginTop: 8 }}>
                      <ActionForm
                        action={endPartner.bind(null, r.id, true)}
                        submitLabel="Rechazar solicitud"
                        variant="danger"
                        confirm={`¿Rechazar la solicitud de ${r.other_name}?`}
                      />
                    </div>
                  </>
                )}
              </li>
            ))}
          </ul>
        )}
      </section>

      <section className="card">
        <h2>Partners con acceso</h2>
        {current.length === 0 ? (
          <p className="muted">Ningún partner tiene acceso a {active.name}.</p>
        ) : (
          <ul className="list">
            {current.map((r) => (
              <li key={r.id}>
                <div className="row">
                  <strong>{r.other_name}</strong>
                  <StatusBadge status={r.status} />
                  <span className="muted small">desde el {formatDate(r.approved_at)}</span>
                </div>
                <p className="small">Permisos: {grantedList(r)}</p>
                {isAdmin && (
                  <details>
                    <summary className="small">Cambiar permisos o revocar</summary>
                    <ActionForm action={grantPartner.bind(null, r.id)} submitLabel="Guardar permisos">
                      <PermissionChecks defaults={Object.fromEntries(PARTNER_PERMISSIONS.map((p) => [p.key, r[p.key]]))} />
                    </ActionForm>
                    <div style={{ marginTop: 8 }}>
                      <ActionForm
                        action={endPartner.bind(null, r.id, false)}
                        submitLabel="Revocar acceso"
                        variant="danger"
                        confirm={`${r.other_name} dejará de ver vuestros datos al instante. ¿Revocar?`}
                      />
                    </div>
                  </details>
                )}
              </li>
            ))}
          </ul>
        )}
        {past.length > 0 && (
          <details>
            <summary className="small muted">Historial ({past.length})</summary>
            <ul className="list">
              {past.map((r) => (
                <li key={r.id} className="row">
                  <span>{r.other_name}</span>
                  <StatusBadge status={r.status} />
                  <span className="muted small">{formatDate(r.revoked_at)}</span>
                </li>
              ))}
            </ul>
          </details>
        )}
      </section>

      {active.is_partner && (
        <>
          <h2 style={{ marginTop: 32 }}>Como partner: mis clientes</h2>
          <section className="card">
            {asPartner.length === 0 ? (
              <p className="muted">Todavía no has conectado con ningún cliente.</p>
            ) : (
              <ul className="list">
                {asPartner.map((r) => (
                  <li key={r.id}>
                    <div className="row">
                      <strong>{r.other_name}</strong>
                      <span className="muted small">CIF/NIF {r.other_tax_id ?? "—"}</span>
                      <StatusBadge status={r.status} />
                    </div>
                    <p className="small">
                      {r.status === "active"
                        ? `Permisos concedidos: ${grantedList(r)}. Entra desde el selector de arriba.`
                        : r.status === "pending"
                          ? "Esperando a que el cliente apruebe y elija tus permisos."
                          : "Sin acceso."}
                    </p>
                    {isAdmin && (r.status === "active" || r.status === "pending") && (
                      <ActionForm
                        action={endPartner.bind(null, r.id, false)}
                        submitLabel={r.status === "pending" ? "Retirar solicitud" : "Dejar de gestionar este cliente"}
                        variant="danger"
                        confirm={`¿Seguro? Perderás el acceso a ${r.other_name}.`}
                      />
                    )}
                  </li>
                ))}
              </ul>
            )}
          </section>

          {isAdmin && (
            <div className="grid">
              <section className="card">
                <h3>Pedir acceso a un cliente que ya usa ClearVendor</h3>
                <ActionForm action={requestClientAccess} submitLabel="Enviar solicitud" pendingLabel="Enviando…">
                  <label className="field">
                    <span>CIF/NIF del cliente</span>
                    <input type="text" name="tax_id" required maxLength={20} placeholder="B12345678" />
                  </label>
                  <p className="small muted">Permisos que solicitas (el cliente decide):</p>
                  <PermissionChecks defaults={{ can_view_documents: true, can_review_documents: true }} />
                </ActionForm>
              </section>
              <section className="card">
                <h3>Crear el espacio de un cliente nuevo</h3>
                <p className="small muted">
                  El cliente tendrá su propio espacio independiente. Tú no verás nada hasta que su responsable entre y
                  te dé permisos.
                </p>
                <ActionForm action={createClientWorkspace} submitLabel="Crear espacio" pendingLabel="Creando…">
                  <label className="field">
                    <span>Nombre del cliente</span>
                    <input type="text" name="name" required minLength={2} maxLength={200} />
                  </label>
                  <label className="field">
                    <span>CIF/NIF</span>
                    <input type="text" name="tax_id" required maxLength={20} />
                  </label>
                  <label className="field">
                    <span>Email del responsable en el cliente</span>
                    <input type="email" name="owner_email" required />
                  </label>
                  <p className="small muted">Permisos que solicitas:</p>
                  <PermissionChecks defaults={{ can_view_documents: true, can_review_documents: true }} />
                </ActionForm>
              </section>
            </div>
          )}
        </>
      )}
    </>
  );
}
