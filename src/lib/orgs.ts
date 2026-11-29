import "server-only";
import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import { ACTIVE_ORG_COOKIE, pickActiveOrg } from "@/lib/active-org";
import type { MyOrganization } from "@/lib/types";

export async function requireUser() {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) redirect("/login");
  return { supabase, user };
}

/** Organizaciones del usuario y la activa. Los permisos los calcula la base de datos. */
export async function loadContext() {
  const { supabase, user } = await requireUser();
  const { data, error } = await supabase.rpc("my_organizations");
  if (error) throw new Error("No se han podido cargar tus organizaciones");
  const orgs = (data ?? []) as MyOrganization[];
  const cookieStore = await cookies();
  const active = pickActiveOrg(orgs, cookieStore.get(ACTIVE_ORG_COOKIE)?.value);
  return { supabase, user, orgs, active };
}

export async function requireActiveOrg() {
  const ctx = await loadContext();
  if (!ctx.active) redirect("/nueva-organizacion");
  return { ...ctx, active: ctx.active };
}
