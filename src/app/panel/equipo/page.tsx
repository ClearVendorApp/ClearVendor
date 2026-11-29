import { redirect } from "next/navigation";
import { ActionForm } from "@/components/action-form";
import { requireActiveOrg } from "@/lib/orgs";
import { can } from "@/lib/active-org";
import { ROLE_HELP, ROLE_LABEL, ROLES } from "@/lib/labels";
import { formatDate } from "@/lib/dates";
import { changeMemberRole, inviteMember } from "@/server/team-actions";
import type { Member, Role } from "@/lib/types";

type Invitation = { id: string; email: string; role: Role; status: string; expires_at: string };

export default async function TeamPage() {
  const { supabase, active } = await requireActiveOrg();
  if (!can(active, "member")) redirect("/panel");
  const isAdmin = can(active, "admin");
  const isOwner = active.role === "owner";

  const { data: members } = await supabase.rpc("list_members", { p_org: active.organization_id });
  const { data: invitations } = isAdmin
    ? await supabase
        .from("member_invitations")
        .select("id, email, role, status, expires_at")
        .eq("organization_id", active.organization_id)
        .eq("status", "pending")
        .gte("expires_at", new Date().toISOString())
        .order("created_at", { ascending: false })
    : { data: [] };

  const assignable = ROLES.filter((r) => isOwner || r !== "owner");

  return (
    <>
      <h1>Equipo</h1>
      <p className="muted">Personas de {active.name} con acceso a ClearVendor.</p>

      <section className="card">
        <div className="table-wrap">
          <table>
            <thead>
              <tr>
                <th>Email</th>
                <th>Rol</th>
                <th>Desde</th>
                {isAdmin && <th>Cambiar</th>}
              </tr>
            </thead>
            <tbody>
              {((members ?? []) as Member[]).map((m) => {
                const editable = isAdmin && !m.is_me && (isOwner || m.role !== "owner");
                return (
                  <tr key={m.user_id}>
                    <td>
                      {m.email} {m.is_me && <span className="badge">Tú</span>}
                      {m.status !== "active" && <span className="badge">Desactivado</span>}
                    </td>
                    <td>{ROLE_LABEL[m.role]}</td>
                    <td>{formatDate(m.created_at)}</td>
                    {isAdmin && (
                      <td>
                        {editable ? (
                          <ActionForm action={changeMemberRole.bind(null, m.user_id)} submitLabel="Guardar" variant="secondary" inline>
                            <select name="role" defaultValue={m.role} aria-label={`Rol de ${m.email}`}>
                              {assignable.map((r) => (
                                <option key={r} value={r}>
                                  {ROLE_LABEL[r]}
                                </option>
                              ))}
                            </select>
                            <select name="status" defaultValue={m.status === "active" ? "active" : "inactive"} aria-label={`Estado de ${m.email}`}>
                              <option value="active">Activo</option>
                              <option value="inactive">Desactivado</option>
                            </select>
                          </ActionForm>
                        ) : (
                          <span className="muted small">—</span>
                        )}
                      </td>
                    )}
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      </section>

      {isAdmin && (
        <div className="grid">
          <section className="card">
            <h2>Invitar a una persona</h2>
            <ActionForm action={inviteMember} submitLabel="Crear invitación" pendingLabel="Creando…">
              <label className="field">
                <span>Email</span>
                <input type="email" name="email" required placeholder="nombre@empresa.es" />
              </label>
              <label className="field">
                <span>Rol</span>
                <select name="role" defaultValue="viewer">
                  {assignable.map((r) => (
                    <option key={r} value={r}>
                      {ROLE_LABEL[r]}: {ROLE_HELP[r]}
                    </option>
                  ))}
                </select>
              </label>
            </ActionForm>
          </section>
          <section className="card">
            <h2>Invitaciones pendientes</h2>
            {(invitations ?? []).length === 0 ? (
              <p className="muted">No hay invitaciones pendientes.</p>
            ) : (
              <ul className="list">
                {((invitations ?? []) as Invitation[]).map((i) => (
                  <li key={i.id}>
                    <div>{i.email}</div>
                    <div className="muted small">
                      {ROLE_LABEL[i.role]} · caduca el {formatDate(i.expires_at)}
                    </div>
                  </li>
                ))}
              </ul>
            )}
          </section>
        </div>
      )}
    </>
  );
}
