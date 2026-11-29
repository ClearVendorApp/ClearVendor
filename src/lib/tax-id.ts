/** Misma regla que private.norm_tax_id en la base de datos. */
export function normalizeTaxId(value: string | null | undefined): string | null {
  const v = (value ?? "").replace(/[^A-Za-z0-9]/g, "").toUpperCase();
  return v === "" ? null : v;
}
