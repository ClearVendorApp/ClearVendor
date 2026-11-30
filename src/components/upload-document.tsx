"use client";

import { useRef, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { createBrowserSupabase } from "@/lib/supabase/browser";
import {
  ACCEPT_ATTR,
  DOCUMENTS_BUCKET,
  MAX_FILE_BYTES,
  buildStoragePath,
  isAllowedMime,
  suggestExpiry,
  validityText,
} from "@/lib/documents";
import { registerDocument } from "@/server/document-actions";
import type { ActionResult } from "@/lib/types";

type Props = {
  orgId: string;
  supplierId: string;
  requirementId: string;
  documentName: string;
  validityMonths: number | null;
  canReview: boolean;
};

/**
 * Sube el archivo directamente del navegador a Storage (carpeta de la
 * organizacion y del proveedor) y despues lo registra en la base de datos.
 */
export function UploadDocument({ orgId, supplierId, requirementId, documentName, validityMonths, canReview }: Props) {
  const router = useRouter();
  const formRef = useRef<HTMLFormElement>(null);
  const [issue, setIssue] = useState("");
  const [expiry, setExpiry] = useState("");
  const [result, setResult] = useState<ActionResult | null>(null);
  const [pending, startTransition] = useTransition();
  const suggested = suggestExpiry(issue, validityMonths);

  function onSubmit(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const form = e.currentTarget;
    const file = (form.elements.namedItem("file") as HTMLInputElement).files?.[0];
    const accept = (form.elements.namedItem("accept") as HTMLInputElement | null)?.checked ?? false;
    setResult(null);
    if (!file) return setResult({ ok: false, message: "Elige un archivo." });
    if (!isAllowedMime(file.type)) return setResult({ ok: false, message: "Solo se admiten archivos PDF, JPG o PNG." });
    if (file.size > MAX_FILE_BYTES) return setResult({ ok: false, message: "El archivo debe pesar menos de 10 MB." });
    if (issue && expiry && expiry < issue) {
      return setResult({ ok: false, message: "La fecha de caducidad no puede ser anterior a la de emisión." });
    }
    if (validityMonths && !issue && !expiry) {
      return setResult({ ok: false, message: "Este documento caduca: indica la fecha de emisión o la de caducidad." });
    }

    startTransition(async () => {
      const documentId = crypto.randomUUID();
      const storagePath = buildStoragePath(orgId, supplierId, documentId, file.name);
      const supabase = createBrowserSupabase();
      const { error: uploadError } = await supabase.storage
        .from(DOCUMENTS_BUCKET)
        .upload(storagePath, file, { contentType: file.type, upsert: false });
      if (uploadError) {
        setResult({ ok: false, message: "No se ha podido subir el archivo. Comprueba tu conexión e inténtalo de nuevo." });
        return;
      }
      const res = await registerDocument({
        documentId,
        supplierId,
        requirementId,
        storagePath,
        fileName: file.name,
        mimeType: file.type,
        size: file.size,
        issueDate: issue,
        expiryDate: expiry,
        accept,
      });
      setResult(res);
      if (res.ok) {
        formRef.current?.reset();
        setIssue("");
        setExpiry("");
        router.refresh();
      }
    });
  }

  return (
    <form ref={formRef} onSubmit={onSubmit} className="form upload-form" aria-label={`Subir ${documentName}`}>
      <label className="field">
        <span>Archivo (PDF, JPG o PNG, máximo 10 MB)</span>
        <input type="file" name="file" accept={ACCEPT_ATTR} required />
      </label>
      <div className="form-row">
        <label className="field">
          <span>Fecha de emisión</span>
          <input type="date" name="issue_date" value={issue} onChange={(e) => setIssue(e.target.value)} />
        </label>
        <label className="field">
          <span>Fecha de caducidad</span>
          <input type="date" name="expiry_date" value={expiry} onChange={(e) => setExpiry(e.target.value)} />
        </label>
      </div>
      <p className="muted small">
        {validityMonths
          ? `Validez habitual: ${validityText(validityMonths)}. ${
              suggested && !expiry
                ? `Si no escribes la caducidad se pondrá el ${new Date(suggested + "T00:00:00").toLocaleDateString("es-ES")}.`
                : "Si solo pones la emisión, la caducidad se calcula sola."
            }`
          : "Este documento normalmente no caduca: las fechas son opcionales."}
      </p>
      {canReview && (
        <label className="check">
          <input type="checkbox" name="accept" defaultChecked />
          <span>Lo he revisado y es correcto: marcarlo como aceptado</span>
        </label>
      )}
      <div className="form-actions">
        <button type="submit" className="btn btn-primary" disabled={pending}>
          {pending ? "Subiendo…" : "Subir documento"}
        </button>
      </div>
      {result && (
        <div className={result.ok ? "notice notice-ok" : "notice notice-error"} role="status">
          <p>{result.message}</p>
        </div>
      )}
    </form>
  );
}
