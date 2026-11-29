"use server";

import { createClient } from "@/lib/supabase/server";
import { siteUrl } from "@/lib/env";
import { safeNext } from "@/lib/safe-next";
import type { ActionResult } from "@/lib/types";

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export async function sendMagicLink(_prev: ActionResult | null, formData: FormData): Promise<ActionResult> {
  const email = String(formData.get("email") ?? "").trim().toLowerCase();
  const next = safeNext(String(formData.get("next") ?? ""));
  if (!EMAIL_RE.test(email)) return { ok: false, message: "Escribe un email válido." };

  const supabase = await createClient();
  const { error } = await supabase.auth.signInWithOtp({
    email,
    options: {
      shouldCreateUser: true,
      emailRedirectTo: `${siteUrl()}/auth/callback?next=${encodeURIComponent(next)}`,
    },
  });
  if (error) {
    if (error.status === 429) return { ok: false, message: "Has pedido varios enlaces seguidos. Espera un minuto." };
    return { ok: false, message: "No hemos podido enviar el enlace. Inténtalo de nuevo." };
  }
  return {
    ok: true,
    message: `Te hemos enviado un enlace a ${email}. Ábrelo en este mismo navegador para entrar.`,
  };
}
