import { ActionForm } from "@/components/action-form";
import { safeNext } from "@/lib/safe-next";
import { sendMagicLink } from "./actions";

export default async function LoginPage({
  searchParams,
}: {
  searchParams: Promise<{ next?: string; error?: string }>;
}) {
  const { next, error } = await searchParams;
  return (
    <main className="container narrow">
      <div className="card">
        <h1>ClearVendor</h1>
        <p className="muted">
          Entra o crea tu cuenta con tu email de trabajo. Te enviaremos un enlace; no hace falta contraseña.
        </p>
        {error && (
          <div className="notice notice-error" role="alert">
            <p>El enlace no es válido o ha caducado. Pide uno nuevo.</p>
          </div>
        )}
        <ActionForm action={sendMagicLink} submitLabel="Enviarme el enlace" pendingLabel="Enviando…">
          <input type="hidden" name="next" value={safeNext(next)} />
          <label className="field">
            <span>Email</span>
            <input type="email" name="email" required autoComplete="email" placeholder="nombre@empresa.es" />
          </label>
        </ActionForm>
      </div>
    </main>
  );
}
