import { describe, expect, it } from "vitest";
import {
  buildStoragePath,
  daysText,
  isAllowedMime,
  isIsoDate,
  isUuid,
  isValidStoragePath,
  safeFileName,
  suggestExpiry,
  validityText,
} from "./documents";
import { friendlyError } from "./errors";

const ORG = "11111111-1111-4111-8111-111111111111";
const SUP = "22222222-2222-4222-8222-222222222222";
const DOC = "33333333-3333-4333-8333-333333333333";

describe("safeFileName", () => {
  it("quita tildes, espacios y caracteres raros", () => {
    expect(safeFileName("Certificación Seguridad Social (marzo).pdf")).toBe("Certificacion-Seguridad-Social-marzo.pdf");
    expect(safeFileName("año 2026 ñ.PDF")).toBe("ano-2026-n.PDF");
  });
  it("nunca deja barras ni rutas", () => {
    expect(safeFileName("../../otra-org/x.pdf")).toBe("x.pdf");
    expect(safeFileName("C:\\Users\\ana\\doc.pdf")).toBe("doc.pdf");
  });
  it("nombre vacio o raro: 'documento'", () => {
    expect(safeFileName("")).toBe("documento");
    expect(safeFileName("···")).toBe("documento");
    expect(safeFileName(null)).toBe("documento");
  });
  it("recorta nombres largos conservando la extension", () => {
    const out = safeFileName("a".repeat(300) + ".pdf");
    expect(out.length).toBe(100);
    expect(out.endsWith(".pdf")).toBe(true);
  });
});

describe("ruta en Storage", () => {
  it("sigue el formato org/proveedor/documento/archivo", () => {
    expect(buildStoragePath(ORG, SUP, DOC, "RC póliza.pdf")).toBe(`${ORG}/${SUP}/${DOC}/RC-poliza.pdf`);
  });
  it("valida que la ruta sea de esa organizacion, proveedor y documento", () => {
    const ok = buildStoragePath(ORG, SUP, DOC, "x.pdf");
    expect(isValidStoragePath(ok, ORG, SUP, DOC)).toBe(true);
    expect(isValidStoragePath(ok, SUP, SUP, DOC)).toBe(false);
    expect(isValidStoragePath(`${ORG}/${SUP}/${DOC}/a/b.pdf`, ORG, SUP, DOC)).toBe(false);
    expect(isValidStoragePath(`${ORG}/${SUP}/${DOC}/`, ORG, SUP, DOC)).toBe(false);
  });
});

describe("suggestExpiry (igual que PostgreSQL: fecha + meses)", () => {
  it("suma meses", () => {
    expect(suggestExpiry("2026-01-15", 1)).toBe("2026-02-15");
    expect(suggestExpiry("2026-03-10", 12)).toBe("2027-03-10");
    expect(suggestExpiry("2026-11-30", 36)).toBe("2029-11-30");
  });
  it("si el dia no existe usa el ultimo del mes", () => {
    expect(suggestExpiry("2026-01-31", 1)).toBe("2026-02-28");
    expect(suggestExpiry("2028-01-31", 1)).toBe("2028-02-29");
  });
  it("sin validez o sin fecha no sugiere nada", () => {
    expect(suggestExpiry("2026-01-15", null)).toBeNull();
    expect(suggestExpiry("", 12)).toBeNull();
  });
});

describe("validaciones", () => {
  it("fechas", () => {
    expect(isIsoDate("2026-02-28")).toBe(true);
    expect(isIsoDate("2026-02-30")).toBe(false);
    expect(isIsoDate("30/02/2026")).toBe(false);
  });
  it("tipos de archivo admitidos (los mismos que el almacen)", () => {
    expect(isAllowedMime("application/pdf")).toBe(true);
    expect(isAllowedMime("image/png")).toBe(true);
    expect(isAllowedMime("application/zip")).toBe(false);
    expect(isAllowedMime("")).toBe(false);
  });
  it("uuid", () => {
    expect(isUuid(ORG)).toBe(true);
    expect(isUuid("x")).toBe(false);
  });
});

describe("textos", () => {
  it("dias hasta caducar", () => {
    expect(daysText(0)).toBe("caduca hoy");
    expect(daysText(12)).toBe("caduca en 12 días");
    expect(daysText(-3)).toBe("caducó hace 3 días");
  });
  it("validez", () => {
    expect(validityText(null)).toBe("Sin caducidad");
    expect(validityText(1)).toBe("1 mes");
    expect(validityText(12)).toBe("1 año");
    expect(validityText(36)).toBe("3 años");
  });
  it("errores de la fase 2 en lenguaje claro", () => {
    expect(friendlyError({ code: "23505", message: 'duplicate key value violates unique constraint "suppliers_organization_id_tax_id_key"' })).toMatch(
      /proveedor con ese CIF/,
    );
    expect(friendlyError({ message: "new row violates row-level security policy for table \"documents\"" })).toMatch(/permiso/);
    expect(friendlyError({ message: "Un rechazo necesita comentario para el contratista" })).toMatch(/motivo/);
  });
});
