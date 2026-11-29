import type { MyOrganization } from "@/lib/types";

export const ACTIVE_ORG_COOKIE = "vf_org";

/**
 * Elige la organizacion activa: la de la cookie si el usuario sigue teniendo
 * acceso; si no, la primera en la que es miembro directo; si no, la primera.
 */
export function pickActiveOrg(orgs: MyOrganization[], cookieValue: string | undefined): MyOrganization | null {
  if (orgs.length === 0) return null;
  return (
    orgs.find((o) => o.organization_id === cookieValue) ??
    orgs.find((o) => o.access === "member") ??
    orgs[0]
  );
}

export function can(org: MyOrganization | null, cap: MyOrganization["caps"][number]): boolean {
  return !!org && org.caps.includes(cap);
}
