import Link from "next/link";

export default function NotFound() {
  return (
    <main className="container narrow">
      <div className="card">
        <h1>Página no encontrada</h1>
        <Link href="/panel">Ir al panel</Link>
      </div>
    </main>
  );
}
