import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { createClient } from "@/lib/supabase/server";
import { ROLE_HELP, ROLE_LABEL } from "@/lib/labels";
import { acceptInvitation } from "@/server/invitation-actions";
import type { Role } from "@/lib/types";

type Preview = { organization_name: string; role: Role; valid: boolean; email_matches: boolean };

export default async function InvitationPage({ params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  const here = `/invitacion/${encodeURIComponent(token)}`;

  if (!user) {
    return (
      <main className="container narrow">
        <div className="card">
          <h1>Te han invitado a ClearVendor</h1>
          <p>Entra con el email en el que has recibido la invitación para aceptarla.</p>
          <Link className="btn btn-primary" href={`/login?next=${encodeURIComponent(here)}`}>
            Entrar para aceptar
          </Link>
        </div>
      </main>
    );
  }

  const { data } = await supabase.rpc("invitation_preview", { p_token: token });
  const inv = (Array.isArray(data) ? data[0] : null) as Preview | null;

  return (
    <main className="container narrow">
      <div className="card">
        {!inv || !inv.valid ? (
          <>
            <h1>Invitación no válida</h1>
            <p>Esta invitación ya se ha usado o ha caducado. Pide a quien te invitó que te envíe una nueva.</p>
            <Link href="/panel">Ir al panel</Link>
          </>
        ) : !inv.email_matches ? (
          <>
            <h1>Esta invitación es para otro email</h1>
            <p>
              Has entrado como <strong>{user.email}</strong>. Sal y vuelve a entrar con el email al que se envió la
              invitación.
            </p>
            <form action="/salir" method="post">
              <button className="btn btn-secondary" type="submit">
                Salir
              </button>
            </form>
          </>
        ) : (
          <>
            <h1>Únete a {inv.organization_name}</h1>
            <p>
              Entrarás como <strong>{ROLE_LABEL[inv.role]}</strong>. {ROLE_HELP[inv.role]}
            </p>
            <ActionForm action={acceptInvitation.bind(null, token)} submitLabel="Aceptar invitación" pendingLabel="Aceptando…" />
          </>
        )}
      </div>
    </main>
  );
}
