import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { DOCUMENTS_BUCKET, isUuid } from "@/lib/documents";

/**
 * Abre un documento con un enlace temporal (1 minuto). Supabase solo lo firma
 * si el usuario tiene permiso para leer ese archivo.
 */
export async function GET(_request: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!isUuid(id)) return new NextResponse("Documento no encontrado", { status: 404 });
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) return new NextResponse("Inicia sesión para ver este documento", { status: 401 });

  const { data: doc } = await supabase.from("documents").select("storage_path").eq("id", id).maybeSingle();
  if (!doc) return new NextResponse("Documento no encontrado", { status: 404 });

  const { data, error } = await supabase.storage.from(DOCUMENTS_BUCKET).createSignedUrl(doc.storage_path, 60);
  if (error || !data?.signedUrl) return new NextResponse("No se ha podido abrir el documento", { status: 404 });
  return NextResponse.redirect(data.signedUrl, { status: 303, headers: { "Cache-Control": "no-store" } });
}
