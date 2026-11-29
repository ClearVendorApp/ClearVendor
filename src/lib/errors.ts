type PgLikeError = { code?: string; message?: string } | null | undefined;

const KNOWN: [RegExp, string][] = [
  [/No autenticado/i, "Tu sesión ha caducado. Vuelve a entrar."],
  [/Sin permiso de revision/i, "No tienes permiso para revisar documentos aquí."],
  [/Sin permiso/i, "No tienes permiso para hacer esto en esta organización."],
  [/Ya existe una organizacion con ese CIF/i, "Ya existe una organización con ese CIF/NIF en ClearVendor."],
  [/El nombre debe tener/i, "El nombre debe tener entre 2 y 200 caracteres."],
  [/CIF\/NIF no parece valido/i, "El CIF/NIF no parece válido."],
  [/Invitacion no valida o caducada/i, "Esta invitación ya se ha usado o ha caducado. Pide una nueva."],
  [/La invitacion pertenece a otro email/i, "Esta invitación es para otro email. Entra con el email al que se envió."],
  [/Solo un owner/i, "Solo un propietario puede gestionar a otros propietarios."],
  [/No puedes cambiar tu propio rol/i, "No puedes cambiar tu propio rol. Pídeselo a otro administrador."],
  [/al menos un owner/i, "La organización debe conservar al menos un propietario activo."],
  [/no esta dada de alta como partner/i, "Esta organización no está dada de alta como partner."],
  [/El usuario no es miembro/i, "Esa persona no pertenece a la organización."],
];

/** Traduce los errores de la base de datos a mensajes claros, sin filtrar detalles internos. */
export function friendlyError(error: PgLikeError): string {
  const msg = error?.message ?? "";
  for (const [re, text] of KNOWN) if (re.test(msg)) return text;
  if (error?.code === "23505") return "Ya existe un registro con esos datos (por ejemplo, el mismo CIF/NIF).";
  if (error?.code === "42501") return "No tienes permiso para hacer esto en esta organización.";
  return "No se ha podido completar la operación. Inténtalo de nuevo.";
}
