/** Solo permite redirigir a rutas internas ("/panel"), nunca a otro dominio. */
export function safeNext(next: string | null | undefined, fallback = "/panel"): string {
  if (!next || !next.startsWith("/") || next.startsWith("//") || next.includes("\\")) return fallback;
  return next;
}
