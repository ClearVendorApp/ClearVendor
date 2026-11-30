"use server";

import { revalidatePath } from "next/cache";
import { requireActiveOrg } from "@/lib/orgs";
import { can } from "@/lib/active-org";
import { friendlyError } from "@/lib/errors";
import { isUuid } from "@/lib/documents";
import type { ActionResult } from "@/lib/types";

const NO_PERMISSION: ActionResult = { ok: false, message: "No tienes permiso para hacer esto en esta organización." };

function done(message: string): ActionResult {
  revalidatePath("/panel", "layout");
  return { ok: true, message };
}

export async function createCategory(_prev: ActionResult | null, formData: FormData): Promise<ActionResult> {
  const { supabase, active } = await requireActiveOrg();
  if (!can(active, "manage")) return NO_PERMISSION;
  const name = String(formData.get("name") ?? "").trim();
  const description = String(formData.get("description") ?? "").trim();
  if (name.length < 2 || name.length > 100) return { ok: false, message: "Escribe un nombre de entre 2 y 100 caracteres." };
  const { error } = await supabase.from("supplier_categories").insert({
    organization_id: active.organization_id,
    name,
    description: description ? description.slice(0, 300) : null,
  });
  if (error) return { ok: false, message: friendlyError(error) };
  return done(`Categoría «${name}» creada. Ahora elige qué documentos pide.`);
}

export async function deleteCategory(categoryId: string, _prev: ActionResult | null): Promise<ActionResult> {
  const { supabase, active } = await requireActiveOrg();
  if (!can(active, "manage") || !isUuid(categoryId)) return NO_PERMISSION;
  const { data, error } = await supabase
    .from("supplier_categories")
    .delete()
    .eq("id", categoryId)
    .eq("organization_id", active.organization_id)
    .select("id");
  if (error) return { ok: false, message: friendlyError(error) };
  if (!data?.length) return NO_PERMISSION;
  return done("Categoría eliminada. Sus proveedores conservan los documentos que ya tenían pedidos.");
}

export async function addCategoryDocument(
  categoryId: string,
  _prev: ActionResult | null,
  formData: FormData,
): Promise<ActionResult> {
  const { supabase, active } = await requireActiveOrg();
  if (!can(active, "manage") || !isUuid(categoryId)) return NO_PERMISSION;
  const typeId = String(formData.get("document_type_id") ?? "");
  if (!isUuid(typeId)) return { ok: false, message: "Elige un tipo de documento." };
  const { error } = await supabase.from("category_document_types").insert({
    organization_id: active.organization_id,
    category_id: categoryId,
    document_type_id: typeId,
    is_mandatory: formData.get("is_mandatory") !== "optional",
  });
  if (error) return { ok: false, message: friendlyError(error) };
  return done("Documento añadido. Se ha pedido a todos los proveedores de esta categoría.");
}

export async function removeCategoryDocument(
  categoryId: string,
  typeId: string,
  _prev: ActionResult | null,
): Promise<ActionResult> {
  const { supabase, active } = await requireActiveOrg();
  if (!can(active, "manage") || !isUuid(categoryId) || !isUuid(typeId)) return NO_PERMISSION;
  const { data, error } = await supabase
    .from("category_document_types")
    .delete()
    .eq("category_id", categoryId)
    .eq("document_type_id", typeId)
    .eq("organization_id", active.organization_id)
    .select("category_id");
  if (error) return { ok: false, message: friendlyError(error) };
  if (!data?.length) return NO_PERMISSION;
  return done("Ya no se pide. Si algún proveedor lo había entregado, se conserva como opcional.");
}

export async function setCategoryDocumentMandatory(
  categoryId: string,
  typeId: string,
  mandatory: boolean,
  _prev: ActionResult | null,
): Promise<ActionResult> {
  const { supabase, active } = await requireActiveOrg();
  if (!can(active, "manage") || !isUuid(categoryId) || !isUuid(typeId)) return NO_PERMISSION;
  const { data, error } = await supabase
    .from("category_document_types")
    .update({ is_mandatory: mandatory })
    .eq("category_id", categoryId)
    .eq("document_type_id", typeId)
    .eq("organization_id", active.organization_id)
    .select("category_id");
  if (error) return { ok: false, message: friendlyError(error) };
  if (!data?.length) return NO_PERMISSION;
  return done(mandatory ? "Ahora es obligatorio." : "Ahora es opcional.");
}

export async function createDocumentType(_prev: ActionResult | null, formData: FormData): Promise<ActionResult> {
  const { supabase, active } = await requireActiveOrg();
  if (!can(active, "manage")) return NO_PERMISSION;
  const name = String(formData.get("name") ?? "").trim();
  const description = String(formData.get("description") ?? "").trim();
  const monthsRaw = String(formData.get("validity_months") ?? "").trim();
  const months = monthsRaw === "" ? null : Number(monthsRaw);
  if (name.length < 2 || name.length > 150) return { ok: false, message: "Escribe un nombre de entre 2 y 150 caracteres." };
  if (months !== null && !(Number.isInteger(months) && months >= 1 && months <= 120)) {
    return { ok: false, message: "La validez debe ser un número de meses entre 1 y 120, o quedar vacía si no caduca." };
  }
  const { error } = await supabase.from("document_types").insert({
    organization_id: active.organization_id,
    name,
    description: description ? description.slice(0, 300) : null,
    default_validity_months: months,
    is_global: false,
  });
  if (error) return { ok: false, message: friendlyError(error) };
  return done(`Tipo de documento «${name}» creado.`);
}
