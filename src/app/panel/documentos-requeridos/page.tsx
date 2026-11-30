import Link from "next/link";
import { redirect } from "next/navigation";
import { ActionForm } from "@/components/action-form";
import { Badge } from "@/components/status-badge";
import { requireActiveOrg } from "@/lib/orgs";
import { can } from "@/lib/active-org";
import { validityText } from "@/lib/documents";
import {
  addCategoryDocument,
  createCategory,
  createDocumentType,
  deleteCategory,
  removeCategoryDocument,
  setCategoryDocumentMandatory,
} from "@/server/catalog-actions";
import type { CategoryDocumentType, DocumentType, SupplierCategory } from "@/lib/types";

export default async function RequiredDocumentsPage() {
  const { supabase, active } = await requireActiveOrg();
  if (!can(active, "read")) redirect("/panel");
  const org = active.organization_id;
  const canManage = can(active, "manage");

  const [{ data: cats }, { data: links }, { data: types }, { data: sups }] = await Promise.all([
    supabase.from("supplier_categories").select("id, name, description").eq("organization_id", org).order("name"),
    supabase.from("category_document_types").select("category_id, document_type_id, is_mandatory").eq("organization_id", org),
    supabase.from("document_types").select("id, name, description, default_validity_months, is_global").order("name"),
    supabase.from("suppliers").select("category_id").eq("organization_id", org).eq("status", "active"),
  ]);
  const categories = (cats ?? []) as SupplierCategory[];
  const catDocs = (links ?? []) as CategoryDocumentType[];
  const docTypes = (types ?? []) as DocumentType[];
  const typeById = new Map(docTypes.map((t) => [t.id, t]));
  const suppliersIn = (catId: string) => (sups ?? []).filter((s) => s.category_id === catId).length;
  const common = docTypes.filter((t) => t.is_global);
  const own = docTypes.filter((t) => !t.is_global);

  return (
    <>
      <h1>Documentos requeridos</h1>
      <p className="muted">
        Agrupa a tus proveedores en categorías (por ejemplo «Limpieza» o «Mantenimiento») y elige qué documentos pide cada
        una. Al asignar una categoría a un proveedor se le piden esos documentos automáticamente. Si un proveedor necesita
        algo más, puedes añadírselo desde su ficha.
      </p>

      <h2>Categorías</h2>
      {categories.length === 0 && <p className="muted">Todavía no hay categorías.</p>}
      {categories.map((c) => {
        const items = catDocs
          .filter((l) => l.category_id === c.id)
          .map((l) => ({ ...l, type: typeById.get(l.document_type_id) }))
          .sort((a, b) => Number(b.is_mandatory) - Number(a.is_mandatory) || (a.type?.name ?? "").localeCompare(b.type?.name ?? ""));
        const used = new Set(items.map((i) => i.document_type_id));
        const addable = docTypes.filter((t) => !used.has(t.id));
        const n = suppliersIn(c.id);
        return (
          <section key={c.id} className="card">
            <div className="row" style={{ alignItems: "baseline" }}>
              <h3 style={{ margin: 0 }}>{c.name}</h3>
              <Link className="muted small" href={`/panel/proveedores?q=${encodeURIComponent(c.name)}`}>
                {n} proveedor{n === 1 ? "" : "es"}
              </Link>
            </div>
            {c.description && <p className="muted small">{c.description}</p>}
            {items.length === 0 ? (
              <p className="muted">Esta categoría todavía no pide ningún documento.</p>
            ) : (
              <ul className="list" style={{ marginTop: 12 }}>
                {items.map((i) => (
                  <li key={i.document_type_id} className="row">
                    <span style={{ flex: 1, minWidth: 200 }}>
                      {i.type?.name ?? "Documento"}{" "}
                      <span className="muted small">· {validityText(i.type?.default_validity_months)}</span>
                    </span>
                    <Badge tone={i.is_mandatory ? "info" : "neutral"}>{i.is_mandatory ? "Obligatorio" : "Opcional"}</Badge>
                    {canManage && (
                      <>
                        <ActionForm
                          action={setCategoryDocumentMandatory.bind(null, c.id, i.document_type_id, !i.is_mandatory)}
                          submitLabel={i.is_mandatory ? "Hacer opcional" : "Hacer obligatorio"}
                          variant="secondary"
                          inline
                        />
                        <ActionForm
                          action={removeCategoryDocument.bind(null, c.id, i.document_type_id)}
                          submitLabel="Quitar"
                          variant="danger"
                          inline
                          confirm={`¿Dejar de pedir «${i.type?.name}» a los proveedores de ${c.name}? Lo ya entregado se conserva.`}
                        />
                      </>
                    )}
                  </li>
                ))}
              </ul>
            )}
            {canManage && (
              <div className="row" style={{ marginTop: 12, alignItems: "flex-start" }}>
                {addable.length > 0 && (
                  <ActionForm action={addCategoryDocument.bind(null, c.id)} submitLabel="Añadir documento" inline>
                    <select name="document_type_id" required defaultValue="" aria-label="Documento a añadir">
                      <option value="" disabled>
                        Añadir un documento…
                      </option>
                      {addable.map((t) => (
                        <option key={t.id} value={t.id}>
                          {t.name}
                        </option>
                      ))}
                    </select>
                    <select name="is_mandatory" defaultValue="mandatory" aria-label="Obligatorio u opcional">
                      <option value="mandatory">Obligatorio</option>
                      <option value="optional">Opcional</option>
                    </select>
                  </ActionForm>
                )}
                <span className="spacer" />
                <ActionForm
                  action={deleteCategory.bind(null, c.id)}
                  submitLabel="Eliminar categoría"
                  variant="danger"
                  inline
                  confirm={`¿Eliminar la categoría «${c.name}»? Sus proveedores se quedan sin categoría, pero conservan los documentos que ya se les pedían.`}
                />
              </div>
            )}
          </section>
        );
      })}

      {canManage && (
        <section className="card">
          <h3>Nueva categoría</h3>
          <ActionForm action={createCategory} submitLabel="Crear categoría">
            <div className="form-row">
              <label className="field">
                <span>Nombre</span>
                <input type="text" name="name" required minLength={2} maxLength={100} placeholder="Limpieza" />
              </label>
              <label className="field">
                <span>Descripción (opcional)</span>
                <input type="text" name="description" maxLength={300} placeholder="Empresas que limpian nuestras oficinas" />
              </label>
            </div>
          </ActionForm>
        </section>
      )}

      <h2 style={{ marginTop: 32 }}>Tipos de documento</h2>
      <div className="grid">
        <section className="card">
          <h3>Habituales en España</h3>
          <p className="muted small">Comunes a todas las empresas. La validez es orientativa: cada documento lleva su fecha.</p>
          <ul className="list">
            {common.map((t) => (
              <li key={t.id}>
                <div>{t.name}</div>
                <div className="muted small">
                  {validityText(t.default_validity_months)}
                  {t.description && <> · {t.description}</>}
                </div>
              </li>
            ))}
          </ul>
        </section>
        <section className="card">
          <h3>Propios de {active.name}</h3>
          {own.length === 0 ? (
            <p className="muted">Todavía no hay tipos propios.</p>
          ) : (
            <ul className="list">
              {own.map((t) => (
                <li key={t.id}>
                  <div>{t.name}</div>
                  <div className="muted small">
                    {validityText(t.default_validity_months)}
                    {t.description && <> · {t.description}</>}
                  </div>
                </li>
              ))}
            </ul>
          )}
          {canManage && (
            <>
              <h3 style={{ marginTop: 16 }}>Crear un tipo propio</h3>
              <ActionForm action={createDocumentType} submitLabel="Crear tipo">
                <label className="field">
                  <span>Nombre</span>
                  <input type="text" name="name" required minLength={2} maxLength={150} placeholder="Certificado de formación en altura" />
                </label>
                <label className="field">
                  <span>Validez habitual en meses</span>
                  <input type="number" name="validity_months" min={1} max={120} placeholder="Vacío si no caduca" />
                </label>
                <label className="field">
                  <span>Descripción (opcional)</span>
                  <input type="text" name="description" maxLength={300} />
                </label>
              </ActionForm>
            </>
          )}
        </section>
      </div>
    </>
  );
}
