"use client";

import { createBrowserClient } from "@supabase/ssr";
import { supabaseEnv } from "@/lib/env";

/**
 * Cliente de Supabase en el navegador, con la sesion del usuario. Solo se usa
 * para subir archivos directamente a Storage (sin pasar por el servidor de la
 * app, que limita el tamano de las peticiones). Las politicas de Storage deciden
 * quien puede subir y donde.
 */
export function createBrowserSupabase() {
  const { url, anonKey } = supabaseEnv();
  return createBrowserClient(url, anonKey);
}
