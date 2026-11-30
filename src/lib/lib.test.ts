import { describe, expect, it } from "vitest";
import { safeNext } from "./safe-next";
import { normalizeTaxId } from "./tax-id";
import { friendlyError } from "./errors";
import { can, pickActiveOrg } from "./active-org";
import type { MyOrganization } from "./types";

describe("safeNext", () => {
  it("acepta rutas internas", () => {
    expect(safeNext("/panel/equipo")).toBe("/panel/equipo");
    expect(safeNext("/invitacion/abc")).toBe("/invitacion/abc");
  });
  it("rechaza redirecciones a otros dominios", () => {
    for (const bad of ["https://malo.com", "//malo.com", "/\\malo.com", "malo", "", null, undefined]) {
      expect(safeNext(bad)).toBe("/panel");
    }
  });
});

describe("normalizeTaxId", () => {
  it("coincide con la regla de la base de datos", () => {
    expect(normalizeTaxId(" b-1234 5678 ")).toBe("B12345678");
    expect(normalizeTaxId("ESB12345678")).toBe("ESB12345678");
    expect(normalizeTaxId(" - ")).toBeNull();
    expect(normalizeTaxId(null)).toBeNull();
  });
});

describe("friendlyError", () => {
  it("traduce errores conocidos", () => {
    expect(friendlyError({ message: "Sin permiso" })).toMatch(/No tienes permiso/);
    expect(friendlyError({ message: "Sin permiso de revision" })).toMatch(/revisar/);
    expect(friendlyError({ message: "La invitacion pertenece a otro email" })).toMatch(/otro email/);
    expect(friendlyError({ code: "23505", message: "duplicate key value violates unique constraint" })).toMatch(/Ya existe/);
  });
  it("no filtra detalles internos", () => {
    const msg = friendlyError({ message: 'relation "private.x" does not exist' });
    expect(msg).not.toMatch(/private/);
  });
});

const org = (o: Partial<MyOrganization>): MyOrganization => ({
  organization_id: "id",
  name: "x",
  tax_id: null,
  is_partner: false,
  access: "member",
  role: "viewer",
  via_partner_org_id: null,
  via_partner_name: null,
  caps: ["member", "read"],
  ...o,
});

describe("pickActiveOrg", () => {
  const partnerSpace = org({ organization_id: "c", access: "partner", caps: ["read"] });
  const own = org({ organization_id: "a" });
  const own2 = org({ organization_id: "b" });

  it("usa la cookie si el usuario sigue teniendo acceso", () => {
    expect(pickActiveOrg([partnerSpace, own, own2], "b")?.organization_id).toBe("b");
  });
  it("ignora una cookie de una organizacion a la que ya no tiene acceso", () => {
    expect(pickActiveOrg([partnerSpace, own], "revocada")?.organization_id).toBe("a");
  });
  it("sin organizaciones devuelve null", () => {
    expect(pickActiveOrg([], "a")).toBeNull();
  });
  it("can() solo mira las capacidades calculadas por la base de datos", () => {
    expect(can(partnerSpace, "read")).toBe(true);
    expect(can(partnerSpace, "admin")).toBe(false);
    expect(can(null, "read")).toBe(false);
  });
});

import { siteUrl } from "./env";

describe("siteUrl", () => {
  it("usa el dominio propio si esta configurado", () => {
    expect(siteUrl({ NEXT_PUBLIC_SITE_URL: "https://app.clearvendor.eu/", VERCEL_URL: "x.vercel.app" })).toBe(
      "https://app.clearvendor.eu",
    );
  });
  it("en Vercel usa el dominio de produccion, no localhost", () => {
    expect(siteUrl({ VERCEL_PROJECT_PRODUCTION_URL: "clear-vendor.vercel.app", VERCEL_URL: "clear-vendor-abc.vercel.app" })).toBe(
      "https://clear-vendor.vercel.app",
    );
    expect(siteUrl({ VERCEL_URL: "clear-vendor-abc.vercel.app" })).toBe("https://clear-vendor-abc.vercel.app");
  });
  it("en desarrollo usa localhost", () => {
    expect(siteUrl({})).toBe("http://localhost:3000");
  });
});
