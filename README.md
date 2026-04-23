# sucapital-supabase

**Repositorio de arquitectura, documentación y propuestas SQL**  
**Empresa:** SuCapital / R&G Capital SAS  
**Propietario:** Juan Fernando Rivas — jrivas@sucapital.com.co  
**Estado:** Arquitectura activa — sin despliegue automático

---

## Propósito

Este repositorio es el **espacio de trabajo arquitectónico y documental** del proyecto de migración del sistema Excel+PowerQuery de SuCapital hacia una aplicación web con Supabase (PostgreSQL) + Next.js.

Aquí viven:
- La documentación operativa verificada (fórmulas, reglas de negocio)
- Las propuestas de schema SQL revisadas por humanos antes de ejecutarse
- Los ADRs (Architecture Decision Records) y notas de diseño
- El contexto de negocio para agentes de IA

**Aquí NO vive:**
- Código de aplicación (frontend, API routes, componentes)
- Migraciones ejecutables listas para producción
- Secrets, variables de entorno, ni credenciales de ningún tipo

---

## Diferencia frente al repo de aplicación

| Aspecto | Este repo (`sucapital-supabase`) | Repo de app (`struktura-web-corporativa`) |
|---|---|---|
| Propósito | Arquitectura, docs, propuestas | Código ejecutable de producción |
| SQL | Propuestas en `proposals/sql/` | Migraciones reales en `supabase/migrations/` |
| Agentes IA | Leen y proponen aquí | Implementan allá |
| Despliegue | Nunca automático | CI/CD normal |
| Audiencia | Arquitectos, analistas, agentes | Desarrolladores |

---

## Estructura del repositorio

```
sucapital-supabase/
│
├── README.md                        ← Este archivo
├── CLAUDE.md                        ← Contexto de negocio para agentes IA
├── .gitignore
│
├── docs/                            ← Documentación operativa verificada
│   ├── ARQUITECTURA_SUPABASE.md     ← Schema completo, 12 tablas, vistas, TypeScript
│   ├── FORMULAS_TRANCHES_SUPABASE.md
│   ├── FORMULAS_FULL_PAYMENTS_SUPABASE.md
│   └── FORMULAS_PARTIAL_PAYMENTS_SUPABASE.md   ← PENDIENTE
│
├── proposals/                       ← PROPUESTAS — requieren triage antes de ejecutar
│   ├── sql/
│   │   ├── 001_public_schema_proposal.sql       ← Schema público (12 tablas)
│   │   └── 002_financial_layer_proposal.sql     ← Schema sucapital (capa financiera)
│   └── architecture/                ← ADRs, diagramas, decisiones de diseño
│
├── context/                         ← Contexto de negocio para agentes
│   └── perfil_flujo_trabajo_claude.md
│
└── triage/                          ← SQL aprobado, listo para mover al repo de app
    └── (vacío — ver proceso de triage abajo)
```

---

## Proceso de triage — SQL propuesto → migración real

**Ningún archivo en `proposals/sql/` se ejecuta directamente en producción.**

El flujo correcto es:

```
proposals/sql/  →  revisión humana  →  triage/  →  struktura-web-corporativa/supabase/migrations/
```

1. Un agente o arquitecto propone SQL en `proposals/sql/`
2. Juan Fernando revisa y aprueba (o devuelve con comentarios)
3. El SQL aprobado se copia a `triage/` con nota de aprobación
4. Un desarrollador lo mueve al repo de app y ejecuta `supabase db push` desde allá
5. Nunca desde este repo

---

## Reglas de gobernanza para agentes (Codex, Gemini, Claude, etc.)

### LO QUE PUEDES HACER en este repo:
- Leer toda la documentación en `docs/` antes de proponer cambios
- Crear o editar archivos en `proposals/sql/` y `proposals/architecture/`
- Actualizar `docs/` cuando descubras errores en fórmulas o reglas de negocio
- Agregar ADRs en `proposals/architecture/`

### LO QUE NO PUEDES HACER:
- Crear o modificar archivos en `triage/` sin aprobación explícita humana
- Mover propuestas de `proposals/` a `triage/` sin instrucción explícita
- Ejecutar ningún SQL de este repo contra ninguna base de datos
- Crear una carpeta `supabase/migrations/` aquí
- Tocar el repo `struktura-web-corporativa` desde este contexto

### SIEMPRE:
- Leer `CLAUDE.md` antes de cualquier tarea de implementación
- Leer el doc relevante en `docs/` antes de proponer SQL
- Marcar los archivos de propuesta con `_proposal` en el nombre
- Dejar comentarios en el SQL que expliquen qué fórmula o regla de negocio implementa cada bloque

---

## Fórmulas críticas (resumen rápido)

**Interés compuesto siempre:**
```
FV = PV × (1 + r)^(t/365)
PV = FV / (1 + r)^(t/365)
```

**Split de commission_pricing:**
- Corredores solo INTERNOS → 60% STRUKTURA / 40% SUCAPITAL
- Al menos un corredor EXTERNO → 50% / 50%

Ver `docs/ARQUITECTURA_SUPABASE.md` para el modelo completo.

---

## Contacto

jrivas@sucapital.com.co
