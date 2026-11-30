"use server";

import { revalidatePath } from "next/cache";
import { requireActiveOrg } from "@/lib/orgs";
import { can } from "@/lib/active-org";
import { friendlyError } from "@/lib/errors";
import { MAX_FILE_BYTES, isAllowedMime, isIsoDate, isUuid, isValidStoragePath } from "@/lib/documents";
import type { ActionResult } from "@/lib/types";

const NO_PERMISSION: ActionResult = { ok: false, message: "No tienes permiso para hacer esto en esta organización." };

export type RegisterDocumentInput = {
  documentId: string;
  supplierId: string;
  requirementId: string;
  storagePath: string;
  fileName: string;
  mimeType: string;
  size: number;
  issueDate: string;
  expiryDate: string;
  accept: boolean;
};

/** Comprueba las fechas: devuelve un mensaje si algo no cuadra. */
function checkDates(issue: string, expiry: string, validityMonths: number | null): string | null {
  if (issue && !isIsoDate(issue)) return "La fecha de emisión no es válida.";
  if (expiry && !isIsoDate(expiry)) return "La fecha de caducidad no es válida.";
  if (issue && expiry && expiry < issue) return "La fecha de caducidad no puede ser anterior a la de emisión.";
  if (validityMonths && !issue && !expiry) {
    return "Este documento caduca: indica la fecha de emisión o la de caducidad.";
  }
  return null;
}

/**
 * Registra un documento cuyo archivo ya se ha subido a Storage desde el navegador.
 * La base de datos vuelve a comprobar permisos, ruta y fechas.
 */
export async function registerDocument(input: RegisterDocumentInput): Promise<ActionResult> {
  const { supabase, user, active } = await requireActiveOrg();
  if (!can(active, "manage")) return NO_PERMISSION;
  const { documentId, supplierId, requirementId, storagePath } = input;
  if (![documentId, supplierId, requirementId].every(isUuid)) return { ok: false, message: "Datos no válidos." };
  if (!isValidStoragePath(storagePath, active.organization_id, supplierId, documentId)) {
    return { ok: false, message: "Datos no válidos." };
  }
  if (!isAllowedMime(input.mimeType)) return { ok: false, message: "Solo se admiten archivos PDF, JPG o PNG." };
  if (!(input.size > 0 && input.size <= MAX_FILE_BYTES)) return { ok: false, message: "El archivo debe pesar menos de 10 MB." };

  const { data: req } = await supabase
    .from("requirement_compliance")
    .select("requirement_id, document_type_id, default_validity_months")
    .eq("requirement_id", requirementId)
    .eq("supplier_id", supplierId)
    .eq("organization_id", active.organization_id)
    .maybeSingle();
  if (!req) return { ok: false, message: "Este documento ya no se pide a este proveedor. Recarga la página." };

  const issue = (input.issueDate ?? "").trim();
  const expiry = (input.expiryDate ?? "").trim();
  const dateError = checkDates(issue, expiry, req.default_validity_months);
  if (dateError) return { ok: false, message: dateError };

  const { error } = await supabase.from("documents").insert({
    id: documentId,
    organization_id: active.organization_id,
    supplier_id: supplierId,
    requirement_id: requirementId,
    document_type_id: req.document_type_id,
    file_name: String(input.fileName ?? "documento").slice(0, 200),
    storage_path: storagePath,
    mime_type: input.mimeType,
    file_size_bytes: Math.round(input.size),
    issue_date: issue || null,
    expiry_date: expiry || null,
    uploaded_by: user.id,
  });
  if (error) return { ok: false, message: friendlyError(error) };

  let message = "Documento subido. Queda pendiente de revisar.";
  if (input.accept && can(active, "review")) {
    const { error: reviewError } = await supabase.rpc("review_document", {
      p_document: documentId,
      p_decision: "accepted",
      p_comments: null,
    });
    message = reviewError
      ? "Documento subido, pero no se ha podido marcar como aceptado. Revísalo en el historial."
      : "Documento subido y aceptado.";
  }
  revalidatePath("/panel", "layout");
  return { ok: true, message };
}

/** Aceptar o rechazar un documento (rechazar exige un motivo para el proveedor). */
export async function reviewDocument(
  documentId: string,
  decision: "accepted" | "rejected",
  _prev: ActionResult | null,
  formData: FormData,
): Promise<ActionResult> {
  const { supabase, active } = await requireActiveOrg();
  if (!can(active, "review") || !isUuid(documentId)) return NO_PERMISSION;
  const comments = String(formData.get("comments") ?? "").trim().slice(0, 1000);
  if (decision === "rejected" && !comments) return { ok: false, message: "Escribe el motivo del rechazo." };

  const { error } = await supabase.rpc("review_document", {
    p_document: documentId,
    p_decision: decision,
    p_comments: comments || null,
  });
  if (error) return { ok: false, message: friendlyError(error) };
  revalidatePath("/panel", "layout");
  return { ok: true, message: decision === "accepted" ? "Documento aceptado." : "Documento rechazado." };
}

/** Corregir las fechas de un documento ya subido. */
export async function updateDocumentDates(
  documentId: string,
  _prev: ActionResult | null,
  formData: FormData,
): Promise<ActionResult> {
  const { supabase, active } = await requireActiveOrg();
  if (!(can(active, "manage") || can(active, "review")) || !isUuid(documentId)) return NO_PERMISSION;
  const issue = String(formData.get("issue_date") ?? "").trim();
  const expiry = String(formData.get("expiry_date") ?? "").trim();
  const dateError = checkDates(issue, expiry, null);
  if (dateError) return { ok: false, message: dateError };

  const { data, error } = await supabase
    .from("documents")
    .update({ issue_date: issue || null, expiry_date: expiry || null })
    .eq("id", documentId)
    .eq("organization_id", active.organization_id)
    .select("id");
  if (error) return { ok: false, message: friendlyError(error) };
  if (!data?.length) return NO_PERMISSION;
  revalidatePath("/panel", "layout");
  return { ok: true, message: "Fechas guardadas." };
}
