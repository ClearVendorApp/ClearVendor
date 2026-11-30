import type { Cap, PartnerPermission, RelationshipStatus, Role } from "@/lib/types";

export const ROLE_LABEL: Record<Role, string> = {
  owner: "Propietario",
  admin: "Administrador",
  manager: "Gestor",
  reviewer: "Revisor",
  viewer: "Consulta",
};

export const ROLE_HELP: Record<Role, string> = {
  owner: "Control total, incluida la facturación y otros propietarios.",
  admin: "Gestiona el equipo, los partners y la configuración.",
  manager: "Gestiona proveedores, documentos requeridos y documentación.",
  reviewer: "Acepta o rechaza la documentación recibida.",
  viewer: "Solo consulta.",
};

export const CAP_LABEL: Record<Cap, string> = {
  member: "Ver el equipo y la suscripción",
  admin: "Gestionar el equipo y los partners",
  read: "Consultar proveedores y su documentación",
  manage: "Decidir qué documentos se piden y subir documentación",
  suppliers: "Dar de alta y editar proveedores",
  review: "Aceptar o rechazar documentación",
  reports: "Ver informes e historial",
};

export const PARTNER_PERMISSIONS: { key: PartnerPermission; field: string; label: string; help: string }[] = [
  { key: "can_view_documents", field: "view", label: "Consultar", help: "Ver contratistas, centros y documentos." },
  { key: "can_review_documents", field: "review", label: "Revisar documentos", help: "Aceptar o rechazar documentación." },
  { key: "can_manage_documents", field: "manage_documents", label: "Gestionar documentación", help: "Crear requisitos e invitar a contratistas." },
  { key: "can_manage_suppliers", field: "manage_suppliers", label: "Gestionar contratistas y centros", help: "Dar de alta y editar contratistas y centros." },
  { key: "can_view_reports", field: "reports", label: "Ver informes", help: "Informes e historial de actividad." },
];

export const STATUS_LABEL: Record<RelationshipStatus, string> = {
  pending: "Pendiente",
  active: "Activo",
  revoked: "Revocado",
  rejected: "Rechazado",
};

export const ROLES: Role[] = ["owner", "admin", "manager", "reviewer", "viewer"];
