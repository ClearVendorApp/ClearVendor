# Agentes y skills de ECC

Selección de [Everything Claude Code](https://github.com/affaan-m/everything-claude-code)
(versión 2.2.3, commit `4adeee6`), licencia MIT (ver `ECC-LICENSE`).
Solo se han copiado los que encajan con ClearVendor: TypeScript, Next.js 15, React 19,
PostgreSQL/Supabase, seguridad, tests y revisión de código. Los ficheros están sin modificar.

## Agentes (`.claude/agents/`)

| Agente | Para qué |
| --- | --- |
| `code-reviewer` | Revisión general de calidad y seguridad de un cambio |
| `typescript-reviewer` | Tipos, async y seguridad en TypeScript |
| `react-reviewer` | Hooks, límites server/client, accesibilidad en `.tsx` |
| `security-reviewer` | Secretos, inyección, autenticación, OWASP Top 10 |
| `database-reviewer` | SQL, migraciones, índices y RLS de Postgres/Supabase |
| `tdd-guide` | Escribir el test antes del código |
| `build-error-resolver` | Arreglar errores de `next build` / `tsc` con cambios mínimos |
| `silent-failure-hunter` | Errores tragados y fallbacks que esconden fallos |
| `pr-test-analyzer` | Si los tests de un PR cubren el comportamiento real |
| `planner` | Plan por pasos para funcionalidades grandes (solo lectura) |

## Skills (`.claude/skills/`)

`typescript-patterns`, `react-patterns`, `frontend-patterns`, `backend-patterns`,
`postgres-patterns`, `database-migrations`, `security-review`, `tdd-workflow`,
`react-testing`, `e2e-testing`, `error-handling`, `verification-loop`, `coding-standards`.

## Notas

- Las reglas propias de este repo mandan sobre las de ECC. En particular: escrituras sensibles
  solo por RPC, helpers en el esquema `private`, `GRANT` explícito para cada tabla nueva y
  pruebas de aislamiento en `supabase/tests`.
- Algunos textos mencionan comandos de ECC (`/react-review`, `/plan`…) o scripts
  (`setup-package-manager.js`) que no se han instalado. Se pueden ignorar: el gestor de
  paquetes de este repo es npm.
- No se han añadido hooks, comandos, reglas globales ni servidores MCP de ECC.
- Para actualizar: volver a copiar estos mismos ficheros desde una versión nueva de ECC y revisar el diff.
