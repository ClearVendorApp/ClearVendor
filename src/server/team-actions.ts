"use server";

import { revalidatePath } from "next/cache";
import { requireActiveOrg } from "@/lib/orgs";
import { friendlyError } from "@/lib/errors";
import { siteUrl } from "@/lib/env";
import { ROLES } from "@/lib/labels";
import type { ActionResult, Role } from "@/lib/types";

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const isRole = (v: string): v is Role => (ROLES as string[]).includes(v);

export async function inviteMember(_prev: ActionResult | null, formData: FormData): Promise<ActionResult> {
  const { supabase, active } = await requireActiveOrg();
  const email = String(formData.get("email") ?? "").trim().toLowerCase();
  const role = String(formData.get("role") ?? "viewer");
  if (!EMAIL_RE.test(email)) return { ok: false, message: "Escribe un email válido." };
  if (!isRole(role)) return { ok: false, message: "Elige un rol." };

  const { data, error } = await supabase.rpc("invite_member", {
    p_org: active.organization_id,
    p_email: email,
    p_role: role,
  });
  const row = Array.isArray(data) ? data[0] : null;
  if (error || !row?.token) return { ok: false, message: friendlyError(error) };

  revalidatePath("/panel/equipo");
  return {
    ok: true,
    message: `Invitación creada para ${email}. Envíale este enlace (solo se muestra ahora; caduca en 7 días). Debe entrar con ese mismo email.`,
    link: `${siteUrl()}/invitacion/${row.token}`,
  };
}

export async function changeMemberRole(
  userId: string,
  _prev: ActionResult | null,
  formData: FormData,
): Promise<ActionResult> {
  const { supabase, active } = await requireActiveOrg();
  const role = String(formData.get("role") ?? "");
  const status = formData.get("status") === "inactive" ? "inactive" : "active";
  if (!isRole(role)) return { ok: false, message: "Elige un rol." };

  const { error } = await supabase.rpc("set_member_role", {
    p_org: active.organization_id,
    p_user: userId,
    p_role: role,
    p_status: status,
  });
  if (error) return { ok: false, message: friendlyError(error) };
  revalidatePath("/panel/equipo");
  return { ok: true, message: "Cambios guardados." };
}
