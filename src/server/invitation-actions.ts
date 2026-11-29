"use server";

import { redirect } from "next/navigation";
import { cookies } from "next/headers";
import { createClient } from "@/lib/supabase/server";
import { ACTIVE_ORG_COOKIE } from "@/lib/active-org";
import { friendlyError } from "@/lib/errors";
import type { ActionResult } from "@/lib/types";

export async function acceptInvitation(token: string, _prev: ActionResult | null, _fd: FormData): Promise<ActionResult> {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("accept_member_invitation", { p_token: token });
  if (error || !data) return { ok: false, message: friendlyError(error) };
  (await cookies()).set(ACTIVE_ORG_COOKIE, String(data), {
    httpOnly: true,
    sameSite: "lax",
    secure: process.env.NODE_ENV === "production",
    path: "/",
    maxAge: 60 * 60 * 24 * 365,
  });
  redirect("/panel");
}
