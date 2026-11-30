import type { ComplianceStatus, SupplierOverall } from "@/lib/types";

export const DOCUMENTS_BUCKET = "clearvendor-documents";
/** Igual que el limite del bucket en la base de datos (10 MB). */
export const MAX_FILE_BYTES = 10 * 1024 * 1024;
export const ALLOWED_MIME = ["application/pdf", "image/jpeg", "image/png"] as const;
export const ACCEPT_ATTR = ".pdf,.jpg,.jpeg,.png,application/pdf,image/jpeg,image/png";

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (v: unknown): v is string => typeof v === "string" && UUID_RE.test(v);

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
/** Fecha "AAAA-MM-DD" valida (la que envian los campos de tipo fecha). */
export function isIsoDate(v: unknown): v is string {
  if (typeof v !== "string" || !DATE_RE.test(v)) return false;
  const d = new Date(`${v}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === v;
}

export function isAllowedMime(mime: string | null | undefined): boolean {
  return !!mime && (ALLOWED_MIME as readonly string[]).includes(mime);
}

/** Nombre de archivo seguro para Storage: sin tildes, espacios ni barras. */
export function safeFileName(name: string | null | undefined): string {
  const raw = (name ?? "").split(/[\\/]/).pop() ?? "";
  const clean = raw
    .normalize("NFD")
    .replace(/[̀-ͯ]/g, "")
    .replace(/[^A-Za-z0-9._-]+/g, "-")
    .replace(/-{2,}/g, "-")
    .replace(/-+\./g, ".")
    .replace(/^[-.]+|[-.]+$/g, "");
  if (!clean) return "documento";
  if (clean.length <= 100) return clean;
  const dot = clean.lastIndexOf(".");
  const ext = dot > 0 && clean.length - dot <= 6 ? clean.slice(dot) : "";
  return clean.slice(0, 100 - ext.length) + ext;
}

/** Ruta en Storage: <organizacion>/<proveedor>/<documento>/<archivo> (la exige la base de datos). */
export function buildStoragePath(orgId: string, supplierId: string, documentId: string, fileName: string): string {
  return `${orgId}/${supplierId}/${documentId}/${safeFileName(fileName)}`;
}

export function isValidStoragePath(path: string, orgId: string, supplierId: string, documentId: string): boolean {
  const prefix = `${orgId}/${supplierId}/${documentId}/`;
  if (!path.startsWith(prefix)) return false;
  const file = path.slice(prefix.length);
  return file.length > 0 && file === safeFileName(file);
}

/**
 * Caducidad sugerida: emision + meses de validez. Si el dia no existe en el
 * mes de destino se usa el ultimo dia del mes (igual que PostgreSQL).
 */
export function suggestExpiry(issueDate: string, months: number | null | undefined): string | null {
  if (!isIsoDate(issueDate) || !months) return null;
  const [y, m, d] = issueDate.split("-").map(Number);
  const target = new Date(Date.UTC(y, m - 1 + months, 1));
  const lastDay = new Date(Date.UTC(target.getUTCFullYear(), target.getUTCMonth() + 1, 0)).getUTCDate();
  target.setUTCDate(Math.min(d, lastDay));
  return target.toISOString().slice(0, 10);
}

export const COMPLIANCE_LABEL: Record<ComplianceStatus, string> = {
  valid: "Vigente",
  expiring: "Por caducar",
  pending_review: "Pendiente de revisar",
  expired: "Caducado",
  rejected: "Rechazado",
  missing: "Falta",
};

export const COMPLIANCE_TONE: Record<ComplianceStatus, Tone> = {
  valid: "ok",
  expiring: "warn",
  pending_review: "info",
  expired: "danger",
  rejected: "danger",
  missing: "danger",
};

export const SUPPLIER_STATUS_LABEL: Record<SupplierOverall, string> = {
  compliant: "Al día",
  expiring: "Por caducar",
  not_compliant: "No está al día",
  no_requirements: "Sin documentos pedidos",
};

export const SUPPLIER_STATUS_TONE: Record<SupplierOverall, Tone> = {
  compliant: "ok",
  expiring: "warn",
  not_compliant: "danger",
  no_requirements: "neutral",
};

export const DOCUMENT_STATUS_LABEL: Record<string, string> = {
  received: "Pendiente de revisar",
  in_review: "En revisión",
  accepted: "Aceptado",
  rejected: "Rechazado",
};

export type Tone = "ok" | "warn" | "danger" | "info" | "neutral";

/** "Caduca en 12 días", "Caducó hace 3 días"... */
export function daysText(days: number | null | undefined): string {
  if (days === null || days === undefined) return "";
  if (days === 0) return "caduca hoy";
  if (days === 1) return "caduca mañana";
  if (days > 1) return `caduca en ${days} días`;
  if (days === -1) return "caducó ayer";
  return `caducó hace ${-days} días`;
}

export function validityText(months: number | null | undefined): string {
  if (!months) return "Sin caducidad";
  if (months % 12 === 0) return months === 12 ? "1 año" : `${months / 12} años`;
  return months === 1 ? "1 mes" : `${months} meses`;
}
