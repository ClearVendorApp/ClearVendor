export type Role = "owner" | "admin" | "manager" | "reviewer" | "viewer";
export type Cap = "member" | "admin" | "read" | "manage" | "suppliers" | "review" | "reports";
export type RelationshipStatus = "pending" | "active" | "revoked" | "rejected";

export type MyOrganization = {
  organization_id: string;
  name: string;
  tax_id: string | null;
  is_partner: boolean;
  access: "member" | "partner";
  role: Role;
  via_partner_org_id: string | null;
  via_partner_name: string | null;
  caps: Cap[];
};

export type Member = {
  user_id: string;
  email: string;
  role: Role;
  status: "active" | "inactive" | "archived";
  created_at: string;
  is_me: boolean;
};

export type PartnerRelationship = {
  id: string;
  side: "client" | "partner";
  other_org_id: string;
  other_name: string;
  other_tax_id: string | null;
  status: RelationshipStatus;
  can_view_documents: boolean;
  can_review_documents: boolean;
  can_manage_documents: boolean;
  can_manage_suppliers: boolean;
  can_view_reports: boolean;
  requested_permissions: Partial<Record<PartnerPermission, boolean>>;
  requested_at: string;
  approved_at: string | null;
  revoked_at: string | null;
};

export type PartnerPermission =
  | "can_view_documents"
  | "can_review_documents"
  | "can_manage_documents"
  | "can_manage_suppliers"
  | "can_view_reports";

export type ActionResult = {
  ok: boolean;
  message: string;
  /** Enlace a mostrar una sola vez (invitaciones). */
  link?: string;
};
