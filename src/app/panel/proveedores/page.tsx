import Link from "next/link";
import { redirect } from "next/navigation";
import { ActionForm } from "@/components/action-form";
import { Badge } from "@/components/status-badge";
import { requireActiveOrg } from "@/lib/orgs";
import { can } from "@/lib/active-org";
import { formatDate } from "@/lib/dates";
import { SUPPLIER_STATUS_LABEL, SUPPLIER_STATUS_TONE } from "@/lib/documents";
import { createSupplier } from "@/server/supplier-actions";
import type { SupplierCategory, SupplierCompliance, SupplierOverall } from "@/lib/types";

const FILTERS: { key: SupplierOverall | "todos" | "archivados"; label: string }[] = [
  { key: "todos", label: "Todos" },
  { key: "not_compliant", label: "No están al día" },
  { key: "expiring", label: "Por caducar" },
  { key: "compliant", label: "Al día" },
  { key: "no_requirements", label: "Sin documentos pedidos" },
  { key: "archivados", label: "Archivados" },
];

export default async function SuppliersPage({ searchParams }: { searchParams: Promise<{ estado?: string; q?: string }> }) {
  const { estado = "todos", q = "" } = await searchParams;
  const { supabase, active } = await requireActiveOrg();
  if (!can(active, "read")) redirect("/panel");
  const canCreate = can(active, "suppliers");

  const [{ data: rows }, { data: cats }] = await Promise.all([
    supabase.from("supplier_compliance").select("*").eq("organization_id", active.organization_id).order("name"),
    supabase.from("supplier_categories").select("id, name, description").eq("organization_id", active.organization_id).order("name"),
  ]);
  const all = (rows ?? []) as SupplierCompliance[];
  const categories = (cats ?? []) as SupplierCategory[];

  const term = q.trim().toLowerCase();
  const list = all.filter((s) => {
    if (estado === "archivados" ? s.status === "active" : s.status !== "active") return false;
    if (estado !== "todos" && estado !== "archivados" && s.overall_status !== estado) return false;
    if (term && !`${s.name} ${s.tax_id ?? ""} ${s.category_name ?? ""}`.toLowerCase().includes(term)) return false;
    return true;
  });
  const count = (k: string) =>
    k === "todos"
      ? all.filter((s) => s.status === "active").length
      : k === "archivados"
        ? all.filter((s) => s.status !== "active").length
        : all.filter((s) => s.status === "active" && s.overall_status === k).length;

  return (
    <>
      <h1>Proveedores</h1>
      <p className="muted">Quién trabaja con {active.name} y si su documentación está al día.</p>

      {canCreate && (
        <details className="card" open={all.length === 0}>
          <summary className="summary-btn">+ Dar de alta un proveedor</summary>
          <ActionForm action={createSupplier} submitLabel="Dar de alta" pendingLabel="Guardando…">
            <div className="form-row">
              <label className="field">
                <span>Nombre o razón social *</span>
                <input type="text" name="name" required minLength={2} maxLength={200} placeholder="Limpiezas Ejemplo SL" />
              </label>
              <label className="field">
                <span>CIF/NIF</span>
                <input type="text" name="tax_id" maxLength={20} placeholder="B12345678" />
              </label>
            </div>
            <div className="form-row">
              <label className="field">
                <span>Email de contacto</span>
                <input type="email" name="email" placeholder="documentacion@proveedor.es" />
              </label>
              <label className="field">
                <span>Teléfono</span>
                <input type="text" name="phone" maxLength={40} />
              </label>
            </div>
            <label className="field">
              <span>Categoría</span>
              <select name="category_id" defaultValue="">
                <option value="">Sin categoría (elegiré los documentos a mano)</option>
                {categories.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.name}
                  </option>
                ))}
              </select>
              <span className="muted small">
                La categoría decide qué documentos se le piden.{" "}
                {categories.length === 0 && (
                  <>
                    Aún no hay categorías: créalas en <Link href="/panel/documentos-requeridos">Documentos requeridos</Link>.
                  </>
                )}
              </span>
            </label>
            <label className="field">
              <span>Actividad o servicio</span>
              <input type="text" name="activity_description" maxLength={500} placeholder="Limpieza de oficinas" />
            </label>
          </ActionForm>
        </details>
      )}

      <nav className="tabs" aria-label="Filtrar por estado">
        {FILTERS.map((f) => (
          <Link
            key={f.key}
            href={`/panel/proveedores?estado=${f.key}${q ? `&q=${encodeURIComponent(q)}` : ""}`}
            className={estado === f.key ? "tab tab-active" : "tab"}
            aria-current={estado === f.key ? "page" : undefined}
          >
            {f.label} <span className="muted">({count(f.key)})</span>
          </Link>
        ))}
      </nav>

      <section className="card">
        <form className="form form-inline" method="get">
          <input type="hidden" name="estado" value={estado} />
          <label className="sr-only" htmlFor="q">
            Buscar
          </label>
          <input id="q" type="text" name="q" defaultValue={q} placeholder="Buscar por nombre, CIF o categoría" />
          <button type="submit" className="btn btn-secondary">
            Buscar
          </button>
        </form>

        {list.length === 0 ? (
          <p className="muted" style={{ marginTop: 16 }}>
            {all.length === 0 ? "Todavía no hay proveedores." : "No hay proveedores con este filtro."}
          </p>
        ) : (
          <div className="table-wrap" style={{ marginTop: 12 }}>
            <table>
              <thead>
                <tr>
                  <th>Proveedor</th>
                  <th>Categoría</th>
                  <th>Estado</th>
                  <th>Documentos obligatorios</th>
                  <th>Próxima caducidad</th>
                </tr>
              </thead>
              <tbody>
                {list.map((s) => (
                  <tr key={s.supplier_id}>
                    <td>
                      <Link href={`/panel/proveedores/${s.supplier_id}`}>{s.name}</Link>
                      <div className="muted small">{s.tax_id ?? "Sin CIF"}</div>
                    </td>
                    <td>{s.category_name ?? <span className="muted">—</span>}</td>
                    <td>
                      <Badge tone={SUPPLIER_STATUS_TONE[s.overall_status]}>{SUPPLIER_STATUS_LABEL[s.overall_status]}</Badge>
                    </td>
                    <td>
                      {s.mandatory_total === 0 ? (
                        <span className="muted">—</span>
                      ) : (
                        <>
                          {s.valid_count + s.expiring_count} de {s.mandatory_total} vigentes
                          <SupplierProblems s={s} />
                        </>
                      )}
                    </td>
                    <td>{s.next_expiry_date ? formatDate(s.next_expiry_date) : <span className="muted">—</span>}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </>
  );
}

function SupplierProblems({ s }: { s: SupplierCompliance }) {
  const parts = [
    s.missing_count && `${s.missing_count} falta${s.missing_count > 1 ? "n" : ""}`,
    s.expired_count && `${s.expired_count} caducado${s.expired_count > 1 ? "s" : ""}`,
    s.rejected_count && `${s.rejected_count} rechazado${s.rejected_count > 1 ? "s" : ""}`,
    s.pending_review_count && `${s.pending_review_count} por revisar`,
  ].filter(Boolean);
  return parts.length ? <div className="muted small">{parts.join(" · ")}</div> : null;
}
