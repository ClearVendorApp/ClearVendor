import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "ClearVendor",
  description: "Gestión documental de contratistas y proveedores",
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="es">
      <body>{children}</body>
    </html>
  );
}
