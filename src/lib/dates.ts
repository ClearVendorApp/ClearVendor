const fmt = new Intl.DateTimeFormat("es-ES", { dateStyle: "medium", timeZone: "Europe/Madrid" });
export function formatDate(value: string | null | undefined): string {
  return value ? fmt.format(new Date(value)) : "—";
}
