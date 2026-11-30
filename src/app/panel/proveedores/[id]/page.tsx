import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { ActionForm } from "@/components/action-form";
import { Badge } from "@/components/status-badge";
import { UploadDocument } from "@/components/upload-document";
import { requireActiveOrg } from "@/lib/orgs";
import { can } from "@/lib/active-org";
import { formatDate } from "@/lib/dates";
import {
  COMPLIANCE_LABEL,
  COMPLIANCE_TONE,
  DOCUMENT_STATUS_LABEL,
  SUPPLIER_STATUS_LABEL,
  SUPPLIER_STATUS_TONE,
  daysText,
  isUuid,
  validityText,
} from "@/lib/documents";
import { addRequirement, removeRequirement, setRequirementMandatory, updateSupplier } from "@/server/supplier-actions";
import { reviewDocument, updateDocumentDates } from "@/server/document-actions";
import type {
  DocumentRow,
  DocumentType,
  RequirementCompliance,
  SupplierCategory,
  SupplierCompliance,
} from "@/lib/types";

type Supplier = SupplierCompliance & { activity_description: string | null };
type Review = { document_id: string; decision: string; comments: string | null; created_at: string };

const FLASH: Record<string, string> = {
  alta: "Proveedor dado de alta. Ya puedes subir su documentación.",
};

export default async function SupplierPage({
  params,
  searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ hecho?: string }>;
}) {
  const { id } = await params;
  const { hecho } = await searchParams;
  if (!isUuid(id)) notFound();
  const { supabase, active } = await requireActiveOrg();
  if (!can(active, "read")) redirect("/panel");
  const org = active.organization_id;
  const canEdit = can(active, "suppliers");
  const canManage = can(active, "manage");
  const canReview = can(active, "review");

  const [{ data: sup }, { data: extra }, { data: reqs }, { data: docs }, { data: types }, { data: cats }] =
    await Promise.all([
      supabase.from("supplier_compliance").select("*").eq("supplier_id", id).eq("organization_id", org).maybeSingle(),
      supabase.from("suppliers").select("activity_description").eq("id", id).eq("organization_id", org).maybeSingle(),
      supabase
        .from("requirement_compliance")
        .select("*")
        .eq("supplier_id", id)
        .eq("organization_id", org)
        .order("is_mandatory", { ascending: false })
        .order("document_type_name"),
      supabase
        .from("documents")
        .select("id, supplier_id, requirement_id, document_type_id, file_name, issue_date, expiry_date, status, uploaded_at")
        .eq("supplier_id", id)
        .eq("organization_id", org)
        .order("uploaded_at", { ascending: false }),
      supabase.from("document_types").select("id, name, description, default_validity_months, is_global").order("name"),
      supabase.from("supplier_categories").select("id, name, description").eq("organization_id", org).order("name"),
    ]);
  if (!sup) notFound();
  const supplier = { ...(sup as SupplierCompliance), activity_description: extra?.activity_description ?? null } as Supplier;
  const requirements = (reqs ?? []) as RequirementCompliance[];
  const documents = (docs ?? []) as DocumentRow[];
  const docTypes = (types ?? []) as DocumentType[];
  const categories = (cats ?? []) as SupplierCategory[];
  const typeName = new Map(docTypes.map((t) => [t.id, t.name]));
  const requiredTypes = new Set(requirements.map((r) => r.document_type_id));
  const addable = docTypes.filter((t) => !requiredTypes.has(t.id));

  const { data: revs } = documents.length
    ? await supabase
        .from("document_reviews")
        .select("document_id, decision, comments, created_at")
        .in(
          "document_id",
          documents.map((d) => d.id),
        )
        .order("created_at", { ascending: false })
    : { data: [] };
  const lastReview = new Map<string, Review>();
  for (const r of (revs ?? []) as Review[]) if (!lastReview.has(r.document_id)) lastReview.set(r.document_id, r);
  const pendingDocs = documents.filter((d) => d.status === "received" || d.status === "in_review");

  return (
    <>
      <p className="small">
        <Link href="/panel/proveedores">← Proveedores</Link>
      </p>
      <div className="row" style={{ alignItems: "baseline" }}>
        <h1 style={{ margin: 0 }}>{supplier.name}</h1>
        <Badge tone={SUPPLIER_STATUS_TONE[supplier.overall_status]}>{SUPPLIER_STATUS_LABEL[supplier.overall_status]}</Badge>
        {supplier.status !== "active" && <Badge tone="neutral">Archivado</Badge>}
      </div>
      <p className="muted">
        {supplier.tax_id ?? "Sin CIF"} · {supplier.category_name ?? "Sin categoría"}
        {supplier.email && <> · {supplier.email}</>}
        {supplier.phone && <> · {supplier.phone}</>}
      </p>
      {hecho && FLASH[hecho] && (
        <div className="notice notice-ok" role="status" style={{ marginBottom: 16 }}>
          <p>{FLASH[hecho]}</p>
        </div>
      )}

      {canReview && pendingDocs.length > 0 && (
        <section className="card card-attention">
          <h2>Pendientes de revisar ({pendingDocs.length})</h2>
          <ul className="list">
            {pendingDocs.map((d) => (
              <li key={d.id}>
                <div className="row">
                  <strong>{typeName.get(d.document_type_id) ?? "Documento"}</strong>
                  <a href={`/panel/documentos/${d.id}/ver`} target="_blank" rel="noopener">
                    Ver {d.file_name}
                  </a>
                  <span className="muted small">
                    Subido el {formatDate(d.uploaded_at)}
                    {d.expiry_date && <> · caduca el {formatDate(d.expiry_date)}</>}
                  </span>
                </div>
                <div className="row" style={{ marginTop: 8, alignItems: "flex-start" }}>
                  <ActionForm action={reviewDocument.bind(null, d.id, "accepted")} submitLabel="Aceptar" inline />
                  <ActionForm
                    action={reviewDocument.bind(null, d.id, "rejected")}
                    submitLabel="Rechazar"
                    variant="danger"
                    inline
                  >
                    <input type="text" name="comments" placeholder="Motivo del rechazo (lo verá el proveedor)" required />
                  </ActionForm>
                </div>
              </li>
            ))}
          </ul>
        </section>
      )}

      <section className="card">
        <h2>Documentos que se le piden</h2>
        {requirements.length === 0 ? (
          <p className="muted">
            Todavía no se le pide ningún documento.{" "}
            {canEdit || canManage
              ? "Asígnale una categoría en «Datos del proveedor» o añade documentos abajo."
              : ""}
          </p>
        ) : (
          <ul className="list">
            {requirements.map((r) => (
              <li key={r.requirement_id}>
                <div className="row">
                  <strong>{r.document_type_name}</strong>
                  <Badge tone={COMPLIANCE_TONE[r.compliance_status]}>{COMPLIANCE_LABEL[r.compliance_status]}</Badge>
                  {!r.is_mandatory && <Badge tone="neutral">Opcional</Badge>}
                </div>
                <div className="muted small">
                  {r.current_expiry_date ? (
                    <>
                      Vigente hasta el {formatDate(r.current_expiry_date)} ({daysText(r.days_to_expiry)})
                    </>
                  ) : r.current_document_id ? (
                    "Entregado, sin fecha de caducidad"
                  ) : (
                    `Validez habitual: ${validityText(r.default_validity_months)}`
                  )}
                  {r.category_id ? " · Lo pide su categoría" : " · Añadido a mano"}
                  {r.latest_document_status === "rejected" && r.latest_document_id && lastReview.get(r.latest_document_id)?.comments && (
                    <> · Último rechazo: «{lastReview.get(r.latest_document_id)?.comments}»</>
                  )}
                </div>
                <div className="row" style={{ marginTop: 6 }}>
                  {r.current_document_id && (
                    <a href={`/panel/documentos/${r.current_document_id}/ver`} target="_blank" rel="noopener" className="small">
                      Ver documento vigente
                    </a>
                  )}
                  {canManage && (
                    <details>
                      <summary className="small link-like">
                        {r.current_document_id ? "Subir una versión nueva" : "Subir documento"}
                      </summary>
                      <UploadDocument
                        orgId={org}
                        supplierId={supplier.supplier_id}
                        requirementId={r.requirement_id}
                        documentName={r.document_type_name}
                        validityMonths={r.default_validity_months}
                        canReview={canReview}
                      />
                    </details>
                  )}
                  {canManage && (
                    <details>
                      <summary className="small link-like">Más opciones</summary>
                      <div className="row" style={{ marginTop: 8 }}>
                        <ActionForm
                          action={setRequirementMandatory.bind(null, r.requirement_id, !r.is_mandatory)}
                          submitLabel={r.is_mandatory ? "Hacerlo opcional" : "Hacerlo obligatorio"}
                          variant="secondary"
                          inline
                        />
                        <ActionForm
                          action={removeRequirement.bind(null, r.requirement_id)}
                          submitLabel="Dejar de pedirlo"
                          variant="danger"
                          inline
                          confirm={`¿Dejar de pedir «${r.document_type_name}» a este proveedor? Los archivos ya subidos se conservan.`}
                        />
                      </div>
                    </details>
                  )}
                </div>
              </li>
            ))}
          </ul>
        )}

        {canManage && addable.length > 0 && (
          <details style={{ marginTop: 16 }}>
            <summary className="summary-btn">+ Pedirle otro documento</summary>
            <ActionForm action={addRequirement.bind(null, supplier.supplier_id)} submitLabel="Añadir">
              <label className="field">
                <span>Documento</span>
                <select name="document_type_id" required defaultValue="">
                  <option value="" disabled>
                    Elige un tipo de documento
                  </option>
                  {addable.map((t) => (
                    <option key={t.id} value={t.id}>
                      {t.name} ({validityText(t.default_validity_months)})
                    </option>
                  ))}
                </select>
              </label>
              <label className="field">
                <span>¿Es obligatorio?</span>
                <select name="is_mandatory" defaultValue="mandatory">
                  <option value="mandatory">Obligatorio: cuenta para estar al día</option>
                  <option value="optional">Opcional: se guarda pero no cuenta</option>
                </select>
              </label>
            </ActionForm>
            <p className="muted small">
              ¿No está en la lista? Crea tipos propios en <Link href="/panel/documentos-requeridos">Documentos requeridos</Link>.
            </p>
          </details>
        )}
      </section>

      <section className="card">
        <h2>Historial de documentos</h2>
        {documents.length === 0 ? (
          <p className="muted">Todavía no se ha subido ningún documento.</p>
        ) : (
          <div className="table-wrap">
            <table>
              <thead>
                <tr>
                  <th>Documento</th>
                  <th>Estado</th>
                  <th>Emisión</th>
                  <th>Caducidad</th>
                  <th>Subido</th>
                </tr>
              </thead>
              <tbody>
                {documents.map((d) => {
                  const review = lastReview.get(d.id);
                  return (
                    <tr key={d.id}>
                      <td>
                        <div>{typeName.get(d.document_type_id) ?? "Documento"}</div>
                        <a href={`/panel/documentos/${d.id}/ver`} target="_blank" rel="noopener" className="small">
                          {d.file_name}
                        </a>
                      </td>
                      <td>
                        {DOCUMENT_STATUS_LABEL[d.status] ?? d.status}
                        {review?.comments && <div className="muted small">«{review.comments}»</div>}
                      </td>
                      <td>{formatDate(d.issue_date)}</td>
                      <td>
                        {formatDate(d.expiry_date)}
                        {(canManage || canReview) && (
                          <details>
                            <summary className="small link-like">Corregir fechas</summary>
                            <ActionForm action={updateDocumentDates.bind(null, d.id)} submitLabel="Guardar" variant="secondary">
                              <label className="field">
                                <span>Emisión</span>
                                <input type="date" name="issue_date" defaultValue={d.issue_date ?? ""} />
                              </label>
                              <label className="field">
                                <span>Caducidad</span>
                                <input type="date" name="expiry_date" defaultValue={d.expiry_date ?? ""} />
                              </label>
                            </ActionForm>
                          </details>
                        )}
                      </td>
                      <td>{formatDate(d.uploaded_at)}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="card">
        <h2>Datos del proveedor</h2>
        {canEdit ? (
          <ActionForm action={updateSupplier.bind(null, supplier.supplier_id)} submitLabel="Guardar cambios">
            <div className="form-row">
              <label className="field">
                <span>Nombre o razón social *</span>
                <input type="text" name="name" required minLength={2} maxLength={200} defaultValue={supplier.name} />
              </label>
              <label className="field">
                <span>CIF/NIF</span>
                <input type="text" name="tax_id" maxLength={20} defaultValue={supplier.tax_id ?? ""} />
              </label>
            </div>
            <div className="form-row">
              <label className="field">
                <span>Email de contacto</span>
                <input type="email" name="email" defaultValue={supplier.email ?? ""} />
              </label>
              <label className="field">
                <span>Teléfono</span>
                <input type="text" name="phone" maxLength={40} defaultValue={supplier.phone ?? ""} />
              </label>
            </div>
            <label className="field">
              <span>Categoría</span>
              <select name="category_id" defaultValue={supplier.category_id ?? ""}>
                <option value="">Sin categoría</option>
                {categories.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.name}
                  </option>
                ))}
              </select>
              <span className="muted small">
                Al cambiar de categoría se le piden los documentos de la nueva. Lo que ya entregó se conserva.
              </span>
            </label>
            <label className="field">
              <span>Actividad o servicio</span>
              <input type="text" name="activity_description" maxLength={500} defaultValue={supplier.activity_description ?? ""} />
            </label>
            <label className="field">
              <span>Situación</span>
              <select name="status" defaultValue={supplier.status === "active" ? "active" : "archived"}>
                <option value="active">Activo</option>
                <option value="archived">Archivado (ya no trabaja con nosotros; no sale en el panel)</option>
              </select>
            </label>
          </ActionForm>
        ) : (
          <dl className="facts">
            <dt>Actividad</dt>
            <dd>{supplier.activity_description ?? "—"}</dd>
            <dt>Alta</dt>
            <dd>{formatDate(supplier.created_at)}</dd>
          </dl>
        )}
      </section>
    </>
  );
}
