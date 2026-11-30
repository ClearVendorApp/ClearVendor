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

// ---- Proveedores y documentos (fase 2) ----

export type ComplianceStatus = "valid" | "expiring" | "pending_review" | "expired" | "rejected" | "missing";
export type SupplierOverall = "compliant" | "expiring" | "not_compliant" | "no_requirements";
export type DocumentStatus = "received" | "in_review" | "accepted" | "rejected";

/** Fila de la vista supplier_compliance. */
export type SupplierCompliance = {
  supplier_id: string;
  organization_id: string;
  name: string;
  tax_id: string | null;
  email: string | null;
  phone: string | null;
  status: "active" | "inactive" | "archived";
  category_id: string | null;
  category_name: string | null;
  created_at: string;
  mandatory_total: number;
  valid_count: number;
  expiring_count: number;
  pending_review_count: number;
  expired_count: number;
  rejected_count: number;
  missing_count: number;
  next_expiry_date: string | null;
  overall_status: SupplierOverall;
};

/** Fila de la vista requirement_compliance. */
export type RequirementCompliance = {
  requirement_id: string;
  organization_id: string;
  supplier_id: string;
  document_type_id: string;
  document_type_name: string;
  default_validity_months: number | null;
  is_mandatory: boolean;
  category_id: string | null;
  description: string | null;
  current_document_id: string | null;
  current_expiry_date: string | null;
  latest_document_id: string | null;
  latest_document_status: DocumentStatus | null;
  latest_uploaded_at: string | null;
  compliance_status: ComplianceStatus;
  days_to_expiry: number | null;
};

export type DocumentType = {
  id: string;
  name: string;
  description: string | null;
  default_validity_months: number | null;
  is_global: boolean;
};

export type SupplierCategory = { id: string; name: string; description: string | null };

export type CategoryDocumentType = { category_id: string; document_type_id: string; is_mandatory: boolean };

export type DocumentRow = {
  id: string;
  supplier_id: string;
  requirement_id: string | null;
  document_type_id: string;
  file_name: string;
  issue_date: string | null;
  expiry_date: string | null;
  status: DocumentStatus;
  uploaded_at: string;
};
