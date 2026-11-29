import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { createOrganization } from "@/server/org-actions";
import { loadContext } from "@/lib/orgs";

export default async function NewOrganizationPage() {
  const { orgs, user } = await loadContext();
  return (
    <main className="container narrow">
      <div className="card">
        <h1>Da de alta tu organización</h1>
        <p className="muted">
          Has entrado como {user.email}. Serás el propietario de la organización y podrás invitar a tu equipo después.
        </p>
        <ActionForm action={createOrganization} submitLabel="Crear organización" pendingLabel="Creando…">
          <label className="field">
            <span>Nombre de la empresa</span>
            <input type="text" name="name" required minLength={2} maxLength={200} placeholder="Industrias Ejemplo SL" />
          </label>
          <label className="field">
            <span>CIF/NIF</span>
            <input type="text" name="tax_id" required maxLength={20} placeholder="B12345678" />
          </label>
          <label className="check">
            <input type="checkbox" name="is_partner" />
            <span>
              Somos un servicio de prevención o asesoría PRL que gestiona la documentación de otras empresas.
              <br />
              <span className="muted small">
                Podrás pedir acceso a tus clientes, pero cada cliente decide qué permisos te da.
              </span>
            </span>
          </label>
        </ActionForm>
      </div>
      {orgs.length > 0 && (
        <p>
          <Link href="/panel">Volver al panel</Link>
        </p>
      )}
    </main>
  );
}
