import Link from "next/link";
import { Badge } from "@/components/status-badge";
import { requireActiveOrg } from "@/lib/orgs";
import { can } from "@/lib/active-org";
import { formatDate } from "@/lib/dates";
import { COMPLIANCE_LABEL, COMPLIANCE_TONE, daysText } from "@/lib/documents";
import { CAP_LABEL, ROLE_HELP, ROLE_LABEL } from "@/lib/labels";
import type { Cap, RequirementCompliance, SupplierCompliance } from "@/lib/types";

const CAP_ORDER: Cap[] = ["read", "suppliers", "manage", "review", "reports", "member", "admin"];
const PROBLEM_ORDER = ["expired", "missing", "rejected", "pending_review"] as const;

export default async function PanelHome() {
  const { supabase, active, orgs } = await requireActiveOrg();
  const managedClients = orgs.filter((o) => o.access === "partner" && o.via_partner_org_id === active.organization_id);
  const canRead = can(active, "read");

  let suppliers: SupplierCompliance[] = [];
  let reqs: RequirementCompliance[] = [];
  if (canRead) {
    const [{ data: s }, { data: r }] = await Promise.all([
      supabase.from("supplier_compliance").select("*").eq("organization_id", active.organization_id).eq("status", "active"),
      supabase
        .from("requirement_compliance")
        .select("*")
        .eq("organization_id", active.organization_id)
        .eq("is_mandatory", true)
        .neq("compliance_status", "valid"),
    ]);
    suppliers = (s ?? []) as SupplierCompliance[];
    reqs = (r ?? []) as RequirementCompliance[];
  }
  const activeIds = new Set(suppliers.map((s) => s.supplier_id));
  const nameOf = new Map(suppliers.map((s) => [s.supplier_id, s.name]));
  const openReqs = reqs.filter((r) => activeIds.has(r.supplier_id));
  const by = (k: SupplierCompliance["overall_status"]) => suppliers.filter((s) => s.overall_status === k).length;
  const problems = openReqs
    .filter((r) => r.compliance_status !== "expiring")
    .sort(
      (a, b) =>
        PROBLEM_ORDER.indexOf(a.compliance_status as (typeof PROBLEM_ORDER)[number]) -
          PROBLEM_ORDER.indexOf(b.compliance_status as (typeof PROBLEM_ORDER)[number]) ||
        (nameOf.get(a.supplier_id) ?? "").localeCompare(nameOf.get(b.supplier_id) ?? ""),
    );
  const expiring = openReqs
    .filter((r) => r.compliance_status === "expiring")
    .sort((a, b) => (a.days_to_expiry ?? 0) - (b.days_to_expiry ?? 0));
  const toReview = openReqs.filter((r) => r.compliance_status === "pending_review").length;

  return (
    <>
      <h1>{active.name}</h1>
      <p className="muted">
        CIF/NIF {active.tax_id ?? "—"}
        {active.is_partner && " · Partner PRL"}
      </p>

      {canRead && suppliers.length === 0 && (
        <section className="card card-attention">
          <h2>Empieza en dos pasos</h2>
          <ol className="caps">
            <li>
              En <Link href="/panel/documentos-requeridos">Documentos requeridos</Link>, crea categorías de proveedor y elige qué
              documentos pide cada una.
            </li>
            <li>
              En <Link href="/panel/proveedores">Proveedores</Link>, da de alta a tus proveedores y sube su documentación.
            </li>
          </ol>
          <p className="muted small">Este panel te dirá en todo momento quién está al día y qué caduca pronto.</p>
        </section>
      )}

      {canRead && suppliers.length > 0 && (
        <>
          <div className="stats">
            <Stat href="/panel/proveedores?estado=compliant" tone="ok" value={by("compliant")} label="Al día" />
            <Stat href="/panel/proveedores?estado=expiring" tone="warn" value={by("expiring")} label="Con algo por caducar" />
            <Stat href="/panel/proveedores?estado=not_compliant" tone="danger" value={by("not_compliant")} label="No están al día" />
            <Stat
              href="/panel/proveedores?estado=no_requirements"
              tone="neutral"
              value={by("no_requirements")}
              label="Sin documentos pedidos"
            />
          </div>
          {toReview > 0 && can(active, "review") && (
            <div className="notice notice-warn" style={{ marginBottom: 16 }}>
              <p>
                Tienes {toReview} documento{toReview === 1 ? "" : "s"} pendiente{toReview === 1 ? "" : "s"} de revisar.
              </p>
            </div>
          )}

          <div className="grid">
            <section className="card">
              <h2>Qué falta</h2>
              {problems.length === 0 ? (
                <p className="muted">Nada pendiente. Todos los documentos obligatorios están entregados y vigentes.</p>
              ) : (
                <ReqList items={problems.slice(0, 12)} nameOf={nameOf} />
              )}
              {problems.length > 12 && (
                <p className="small">
                  <Link href="/panel/proveedores?estado=not_compliant">Ver los {problems.length} pendientes</Link>
                </p>
              )}
            </section>
            <section className="card">
              <h2>Caduca en los próximos 30 días</h2>
              {expiring.length === 0 ? (
                <p className="muted">Nada caduca en los próximos 30 días.</p>
              ) : (
                <ReqList items={expiring.slice(0, 12)} nameOf={nameOf} showExpiry />
              )}
            </section>
          </div>
        </>
      )}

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
            <h2>Tu organización</h2>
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
                  Si trabajas con un servicio de prevención, revisa sus solicitudes en <Link href="/panel/partners">Partners</Link>.
                </li>
              )}
            </ul>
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

function Stat({ href, tone, value, label }: { href: string; tone: string; value: number; label: string }) {
  return (
    <Link href={href} className={`stat stat-${tone}`}>
      <span className="stat-value">{value}</span>
      <span className="stat-label">{label}</span>
    </Link>
  );
}

function ReqList({
  items,
  nameOf,
  showExpiry = false,
}: {
  items: RequirementCompliance[];
  nameOf: Map<string, string>;
  showExpiry?: boolean;
}) {
  return (
    <ul className="list">
      {items.map((r) => (
        <li key={r.requirement_id}>
          <div className="row">
            <Link href={`/panel/proveedores/${r.supplier_id}`}>{nameOf.get(r.supplier_id)}</Link>
            <Badge tone={COMPLIANCE_TONE[r.compliance_status]}>{COMPLIANCE_LABEL[r.compliance_status]}</Badge>
          </div>
          <div className="muted small">
            {r.document_type_name}
            {showExpiry && r.current_expiry_date && (
              <>
                {" "}
                · {formatDate(r.current_expiry_date)} ({daysText(r.days_to_expiry)})
              </>
            )}
          </div>
        </li>
      ))}
    </ul>
  );
}
