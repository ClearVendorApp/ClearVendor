"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { requireActiveOrg } from "@/lib/orgs";
import { friendlyError } from "@/lib/errors";
import { siteUrl } from "@/lib/env";
import { PARTNER_PERMISSIONS } from "@/lib/labels";
import { normalizeTaxId } from "@/lib/tax-id";
import type { ActionResult, PartnerPermission } from "@/lib/types";

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

function readPermissions(formData: FormData): Record<PartnerPermission, boolean> {
  const out = {} as Record<PartnerPermission, boolean>;
  for (const p of PARTNER_PERMISSIONS) out[p.key] = formData.get(p.field) === "on";
  // Cualquier permiso implica poder consultar (igual que la base de datos).
  if (Object.values(out).some(Boolean)) out.can_view_documents = true;
  return out;
}

function done(message: string): ActionResult {
  revalidatePath("/panel", "layout");
  return { ok: true, message };
}

// ---- Lado cliente: el cliente concede, ajusta, rechaza o revoca ----

export async function grantPartner(relId: string, _prev: ActionResult | null, formData: FormData): Promise<ActionResult> {
  const { supabase } = await requireActiveOrg();
  const p = readPermissions(formData);
  if (!p.can_view_documents) {
    return { ok: false, message: "Marca al menos un permiso. Para quitar todo el acceso, usa «Revocar»." };
  }
  const { error } = await supabase.rpc("set_partner_permissions", {
    p_relationship: relId,
    p_view: p.can_view_documents,
    p_review: p.can_review_documents,
    p_manage_documents: p.can_manage_documents,
    p_manage_suppliers: p.can_manage_suppliers,
    p_reports: p.can_view_reports,
  });
  if (error) return { ok: false, message: friendlyError(error) };
  // La fila cambia de seccion (pendiente -> con acceso): avisamos arriba de la pagina.
  revalidatePath("/panel", "layout");
  redirect("/panel/partners?hecho=permisos");
}

export async function endPartner(
  relId: string,
  reject: boolean,
  _prev: ActionResult | null,
  _formData: FormData,
): Promise<ActionResult> {
  const { supabase } = await requireActiveOrg();
  const { error } = await supabase.rpc("revoke_partner", { p_relationship: relId, p_reject: reject });
  if (error) return { ok: false, message: friendlyError(error) };
  revalidatePath("/panel", "layout");
  redirect(`/panel/partners?hecho=${reject ? "rechazado" : "revocado"}`);
}

// ---- Lado partner: pide acceso o crea el espacio del cliente ----

export async function requestClientAccess(_prev: ActionResult | null, formData: FormData): Promise<ActionResult> {
  const { supabase, active } = await requireActiveOrg();
  const taxId = normalizeTaxId(String(formData.get("tax_id") ?? ""));
  if (!taxId) return { ok: false, message: "Escribe el CIF/NIF del cliente." };
  const requested = readPermissions(formData);

  const { data, error } = await supabase.rpc("request_client_access", {
    p_partner_org: active.organization_id,
    p_client_tax_id: taxId,
    p_requested: requested,
  });
  if (error) return { ok: false, message: friendlyError(error) };
  if (!data) {
    return {
      ok: false,
      message:
        "No se ha podido enviar la solicitud. Comprueba el CIF/NIF o si ya tienes una solicitud o un acceso con esa empresa. Si tu cliente aún no usa ClearVendor, crea su espacio.",
    };
  }
  return done("Solicitud enviada. El cliente la verá en su apartado Partners y decidirá qué permisos te concede.");
}

export async function createClientWorkspace(_prev: ActionResult | null, formData: FormData): Promise<ActionResult> {
  const { supabase, active } = await requireActiveOrg();
  const name = String(formData.get("name") ?? "").trim();
  const taxId = normalizeTaxId(String(formData.get("tax_id") ?? ""));
  const email = String(formData.get("owner_email") ?? "").trim().toLowerCase();
  if (name.length < 2) return { ok: false, message: "Escribe el nombre del cliente." };
  if (!taxId) return { ok: false, message: "Escribe el CIF/NIF del cliente." };
  if (!EMAIL_RE.test(email)) return { ok: false, message: "Escribe el email de la persona responsable en el cliente." };

  const { data, error } = await supabase.rpc("create_client_workspace", {
    p_partner_org: active.organization_id,
    p_name: name,
    p_tax_id: taxId,
    p_owner_email: email,
    p_requested: readPermissions(formData),
  });
  const row = Array.isArray(data) ? data[0] : null;
  if (error || !row?.owner_invitation_token) return { ok: false, message: friendlyError(error) };

  revalidatePath("/panel", "layout");
  return {
    ok: true,
    message: `Espacio de ${name} creado. Envía este enlace a ${email} (solo se muestra ahora; caduca en 30 días). Al entrar será propietario y decidirá qué permisos os da.`,
    link: `${siteUrl()}/invitacion/${row.owner_invitation_token}`,
  };
}
