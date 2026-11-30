"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { requireActiveOrg } from "@/lib/orgs";
import { can } from "@/lib/active-org";
import { friendlyError } from "@/lib/errors";
import { normalizeTaxId } from "@/lib/tax-id";
import { isUuid } from "@/lib/documents";
import type { ActionResult } from "@/lib/types";

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const NO_PERMISSION: ActionResult = { ok: false, message: "No tienes permiso para hacer esto en esta organización." };

type SupplierFields = {
  name: string;
  tax_id: string | null;
  email: string | null;
  phone: string | null;
  activity_description: string | null;
  category_id: string | null;
};

function readSupplier(formData: FormData): SupplierFields | string {
  const name = String(formData.get("name") ?? "").trim();
  const taxId = normalizeTaxId(String(formData.get("tax_id") ?? ""));
  const email = String(formData.get("email") ?? "").trim().toLowerCase();
  const phone = String(formData.get("phone") ?? "").trim();
  const activity = String(formData.get("activity_description") ?? "").trim();
  const category = String(formData.get("category_id") ?? "");
  if (name.length < 2 || name.length > 200) return "Escribe el nombre del proveedor (entre 2 y 200 caracteres).";
  if (taxId && (taxId.length < 8 || taxId.length > 15)) return "El CIF/NIF no parece válido.";
  if (email && !EMAIL_RE.test(email)) return "Escribe un email válido o déjalo vacío.";
  if (category && !isUuid(category)) return "Elige una categoría de la lista.";
  return {
    name,
    tax_id: taxId,
    email: email || null,
    phone: phone ? phone.slice(0, 40) : null,
    activity_description: activity ? activity.slice(0, 500) : null,
    category_id: category || null,
  };
}

export async function createSupplier(_prev: ActionResult | null, formData: FormData): Promise<ActionResult> {
  const { supabase, user, active } = await requireActiveOrg();
  if (!can(active, "suppliers")) return NO_PERMISSION;
  const fields = readSupplier(formData);
  if (typeof fields === "string") return { ok: false, message: fields };

  const { data, error } = await supabase
    .from("suppliers")
    .insert({ ...fields, organization_id: active.organization_id, created_by: user.id })
    .select("id")
    .single();
  if (error || !data) return { ok: false, message: friendlyError(error) };

  revalidatePath("/panel", "layout");
  redirect(`/panel/proveedores/${data.id}?hecho=alta`);
}

export async function updateSupplier(
  supplierId: string,
  _prev: ActionResult | null,
  formData: FormData,
): Promise<ActionResult> {
  const { supabase, active } = await requireActiveOrg();
  if (!can(active, "suppliers") || !isUuid(supplierId)) return NO_PERMISSION;
  const fields = readSupplier(formData);
  if (typeof fields === "string") return { ok: false, message: fields };
  const status = formData.get("status") === "archived" ? "archived" : "active";

  const { data, error } = await supabase
    .from("suppliers")
    .update({ ...fields, status })
    .eq("id", supplierId)
    .eq("organization_id", active.organization_id)
    .select("id");
  if (error) return { ok: false, message: friendlyError(error) };
  if (!data?.length) return NO_PERMISSION;

  revalidatePath("/panel", "layout");
  return { ok: true, message: "Datos guardados." };
}

/** Pedir un documento mas a un proveedor (ademas de los de su categoria). */
export async function addRequirement(
  supplierId: string,
  _prev: ActionResult | null,
  formData: FormData,
): Promise<ActionResult> {
  const { supabase, user, active } = await requireActiveOrg();
  if (!can(active, "manage") || !isUuid(supplierId)) return NO_PERMISSION;
  const typeId = String(formData.get("document_type_id") ?? "");
  if (!isUuid(typeId)) return { ok: false, message: "Elige un tipo de documento." };
  const mandatory = formData.get("is_mandatory") !== "optional";

  const { error } = await supabase.from("document_requirements").insert({
    organization_id: active.organization_id,
    supplier_id: supplierId,
    document_type_id: typeId,
    is_mandatory: mandatory,
    created_by: user.id,
  });
  if (error) return { ok: false, message: friendlyError(error) };

  revalidatePath("/panel", "layout");
  return { ok: true, message: "Documento añadido a la lista de este proveedor." };
}

/** Dejar de pedir un documento. Los archivos ya subidos se conservan en el historial. */
export async function removeRequirement(requirementId: string, _prev: ActionResult | null): Promise<ActionResult> {
  const { supabase, active } = await requireActiveOrg();
  if (!can(active, "manage") || !isUuid(requirementId)) return NO_PERMISSION;
  const { data, error } = await supabase
    .from("document_requirements")
    .delete()
    .eq("id", requirementId)
    .eq("organization_id", active.organization_id)
    .select("id");
  if (error) return { ok: false, message: friendlyError(error) };
  if (!data?.length) return NO_PERMISSION;
  revalidatePath("/panel", "layout");
  return { ok: true, message: "Ya no se pide este documento." };
}

/** Cambiar un documento pedido entre obligatorio y opcional. */
export async function setRequirementMandatory(
  requirementId: string,
  mandatory: boolean,
  _prev: ActionResult | null,
): Promise<ActionResult> {
  const { supabase, active } = await requireActiveOrg();
  if (!can(active, "manage") || !isUuid(requirementId)) return NO_PERMISSION;
  const { data, error } = await supabase
    .from("document_requirements")
    .update({ is_mandatory: mandatory })
    .eq("id", requirementId)
    .eq("organization_id", active.organization_id)
    .select("id");
  if (error) return { ok: false, message: friendlyError(error) };
  if (!data?.length) return NO_PERMISSION;
  revalidatePath("/panel", "layout");
  return { ok: true, message: mandatory ? "Ahora es obligatorio." : "Ahora es opcional." };
}
