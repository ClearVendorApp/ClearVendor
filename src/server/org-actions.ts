"use server";

import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { ACTIVE_ORG_COOKIE } from "@/lib/active-org";
import { friendlyError } from "@/lib/errors";
import { normalizeTaxId } from "@/lib/tax-id";
import type { ActionResult } from "@/lib/types";

async function setActiveCookie(orgId: string) {
  const store = await cookies();
  store.set(ACTIVE_ORG_COOKIE, orgId, {
    httpOnly: true,
    sameSite: "lax",
    secure: process.env.NODE_ENV === "production",
    path: "/",
    maxAge: 60 * 60 * 24 * 365,
  });
}

/** Alta transaccional: la funcion de la base de datos crea organizacion, owner y prueba. */
export async function createOrganization(_prev: ActionResult | null, formData: FormData): Promise<ActionResult> {
  const name = String(formData.get("name") ?? "").trim();
  const taxId = normalizeTaxId(String(formData.get("tax_id") ?? ""));
  const isPartner = formData.get("is_partner") === "on";
  if (name.length < 2) return { ok: false, message: "Escribe el nombre de la organización." };
  if (!taxId) return { ok: false, message: "Escribe el CIF/NIF de la organización." };

  const supabase = await createClient();
  const { data, error } = await supabase.rpc("create_organization", {
    p_name: name,
    p_country_code: "ES",
    p_tax_id: taxId,
    p_is_partner: isPartner,
  });
  if (error || !data) return { ok: false, message: friendlyError(error) };

  await setActiveCookie(String(data));
  revalidatePath("/panel", "layout");
  redirect("/panel");
}

/** El selector solo guarda la preferencia; el acceso real lo decide la base de datos. */
export async function switchOrganization(formData: FormData) {
  const orgId = String(formData.get("organization_id") ?? "");
  if (/^[0-9a-f-]{36}$/i.test(orgId)) await setActiveCookie(orgId);
  revalidatePath("/panel", "layout");
  redirect("/panel");
}
