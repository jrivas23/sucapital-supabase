# SuCapital — Migración Supabase
**Empresa:** SuCapital / R&G Capital SAS
**Proyecto:** Reemplazar el sistema Excel+Power Query por una aplicación web con Supabase (PostgreSQL)
**Stack:** Next.js / TypeScript / Supabase
**Fecha snapshot:** 2026-04-28

---

## GOBERNANZA DE ESTE REPO (leer primero)

Este repo (`sucapital-supabase`) es de **arquitectura, documentación y propuestas**.
El repo de la aplicación es `struktura-web-corporativa` (separado, no tocar desde aquí).

| Directorio | Propósito | Editable por agentes |
|---|---|---|
| `docs/` | Documentación operativa verificada | Solo correcciones con evidencia numérica |
| `proposals/sql/` | SQL propuesto, pendiente de triage | Sí, crear y editar libremente |
| `proposals/architecture/` | ADRs y decisiones de diseño | Sí |
| `triage/` | SQL aprobado listo para mover al repo de app | Solo con aprobación humana explícita |
| `context/` | Contexto de negocio para agentes | Solo lectura |

**Regla absoluta:** ningún archivo de este repo se ejecuta directamente contra ninguna base de datos.
Las migraciones reales viven en `struktura-web-corporativa/supabase/migrations/`.

**Proceso de triage:**
```
proposals/sql/  →  revisión humana  →  triage/  →  struktura-web-corporativa/supabase/migrations/
```

---

## NEGOCIO: Factoring (Compra de cartera al descuento)

SuCapital intermedia la compra de facturas (documentos de cobro) por parte de inversionistas (compradores). El flujo es:

1. Un proveedor tiene una factura por cobrar a un pagador
2. SuCapital compra esa factura con descuento (el proveedor recibe cash antes del vencimiento)
3. Inversionistas (compradores) financian la compra — cada uno toma un "tranche" de la factura
4. Cuando el pagador cancela la factura, SuCapital distribuye el dinero a los inversionistas con su rendimiento

**Vocabulario clave:**
- `operation` — compra de una factura específica
- `doc` — el documento (factura) comprado
- `tranche` — porción de la factura asignada a un inversionista específico
- `buyer` / comprador — el inversionista que pone el dinero
- `full_payment` — pago total de una factura (un solo pago que liquida el tranche)
- `partial_payment` — abono parcial a una factura (puede haber varios por tranche)
- `disponibilidad` — saldo disponible de un comprador para nuevas operaciones

---

## ESTRUCTURA DE EMPRESAS

- **STRUKTURA**: administra información, trazabilidad y cálculos. **No tiene cuentas bancarias.** No tiene schema propio en la BD.
- **SUCAPITAL**: tiene todas las cuentas bancarias:
  - **Cuenta compradores** (terceros / contable cuenta 28): recursos de los inversionistas
  - **Cuenta ingreso propio**: ingresos de SUCAPITAL

---

## ARQUITECTURA DE LA BASE DE DATOS

**Documento completo:** `docs/ARQUITECTURA_SUPABASE.md`

Dos schemas en Supabase:
- **`public`** — datos operacionales (tranches, pagos, disponibilidad)
- **`sucapital`** — capa financiera (movimientos reales de caja, comisiones)

### Tablas principales (en orden de INSERT):
```
operations → docs → uso_disponibilidad → tranches
                                       ↓
                              full_payments | partial_payments
```

### Tablas de soporte:
- `counterparties` — compradores, vendedores y pagadores (tabla unificada)
- `corredores` — intermediarios (`corredor_type`: INTERNO | EXTERNO)
- `asignacion_corredores` — corredores por operación
- `uso_disponibilidad` — registro de reinversiones
- `snapshots_disponibilidad` — cortes de disponibilidad
- `availability_adjustments` — GMF y ajustes manuales

### Vistas SQL calculadas (`public`):
- `tranches_enriched` — tranches con Valor Actual, Saldo FV, Estado
- `disponibilidad_por_comprador` — saldo disponible por comprador
- `pagos_consolidados` — todos los pagos (full + partial) por tranche
- `vencimientos` — tranches activos ordenados por fecha de vencimiento

### Tablas capa financiera (`sucapital` schema):
- `sucapital.subledger_entries` — movimientos de caja por comprador
- `sucapital.recaudo_events` — recaudos del pagador
- `sucapital.commission_entries` — comisiones devengadas con split explícito

---

## MODELO FINANCIERO — COMISIONES Y SUBLEDGER

### Split de `commission_pricing`:
| Tipo corredor en la operación | STRUKTURA | SUCAPITAL |
|---|---|---|
| Solo INTERNOS (o sin corredor) | **60%** | **40%** |
| Al menos un EXTERNO | **50%** | **50%** |

`corredor_type` está en la tabla `corredores`. Si la operación tiene cualquier corredor EXTERNO en `asignacion_corredores`, se aplica 50/50.

### Flujo de caja Día 0 por tranche (desde cuenta compradores SUCAPITAL):
```
- pv_deal_pricing             → GIRO_VENDEDOR (al vendedor de la factura)
- commission × 0.60 (o 0.50) → GIRO_COMISION_STRUKTURA
- commission × 0.40 (o 0.50) → GIRO_COMISION_SUCAPITAL (a cuenta propia SUCAPITAL)
```

### Tipos de movimiento en `sucapital.subledger_entries`:
- `INGRESO_COMPRADOR` — capital nuevo o reinversión del comprador
- `GIRO_VENDEDOR` — pago al vendedor (`pv_deal_pricing`)
- `GIRO_COMISION_STRUKTURA` — comisión girada a STRUKTURA
- `GIRO_COMISION_SUCAPITAL` — comisión transferida a ingreso propio SUCAPITAL
- `RECAUDO_PAGADOR` — recaudo del pagador al vencimiento
- `RETORNO_COMPRADOR` — retorno de capital + rendimiento al comprador (`payout_to_buyer`)

---

## FÓRMULAS FINANCIERAS CRÍTICAS

> ⚠️ **Autoridad:** `docs/EXCEL_TO_SUPABASE_FINANCIAL_CONTRACT.md` tiene precedencia sobre cualquier otro documento en caso de contradicción.

### Paso 1 — Dos tasas distintas, dos tratamientos distintos

El sistema maneja dos tasas con orígenes y naturalezas diferentes:

| Tasa | Tabla | Naturaleza | Conversión requerida |
|---|---|---|---|
| `deal_discount_monthly_pct` | `operations` | Tasa de descuento **mensual anticipada** (se cobra sobre FV al inicio) | **SÍ** — ver fórmula abajo |
| `buyer_rate_annual_pct` | `tranches` | Tasa **EA directa** — ya viene expresada como Efectiva Anual en % | **NO** — solo dividir por 100 |

**Conversión de deal_discount_monthly_pct → deal_rate_annual_ea (en operations):**
```
d                  = deal_discount_monthly_pct / 100
deal_rate_annual_ea = (1 − d)^(−12) − 1
```

**Por qué la fórmula canónica y no `(1+d)^12-1`:** porque `d` es anticipada — primero se convierte a tasa vencida mensual `i = d/(1-d)`, luego se compone. La forma canónica hace ambos pasos en uno. Usar `(1+d)^12-1` subestima el EA real.

**buyer_rate_dec en tranches — columna GENERATED, sin conversión:**
```
buyer_rate_dec = buyer_rate_annual_pct / 100.0
```

### Paso 2 — Interés COMPUESTO siempre
```
FV = PV × (1 + r)^(t/365)    ← r es siempre EA en decimal; NUNCA interés simple
```

### TRANCHES — campos calculados al INSERT:
```typescript
// deal_rate_annual_ea viene calculado en operations al INSERT de la operación:
// d = deal_discount_monthly_pct / 100
// deal_rate_annual_ea = Math.pow(1 - d, -12) - 1

// buyer_rate_dec es GENERATED ALWAYS en la tabla: buyer_rate_annual_pct / 100
// No se calcula en el Server Action — PostgreSQL lo genera automáticamente.

// Precios (congelados al INSERT — representan el acuerdo del día):
const fv_portion         = fv_input
const pv_buyer_pricing   = fv_portion / Math.pow(1 + buyer_rate_dec, days_pricing/365)
const pv_deal_pricing    = fv_portion / Math.pow(1 + deal_rate_annual_ea, days_pricing/365)
const commission_pricing = pv_buyer_pricing - pv_deal_pricing
```

### FULL_PAYMENTS — usuario ingresa tranche_doc_number + payment_date:
```typescript
const days_from_trade = differenceInDays(payment_date, trade_date)
const pv_settled      = tranche.pv_buyer_pricing
const payout_to_buyer = pv_settled * Math.pow(1 + r, days_from_trade/365)
const saldo_cobertura = payout_to_buyer * Math.pow(1 + r, dias_cobertura/365) - payout_to_buyer
```

### PARTIAL_PAYMENTS — usuario ingresa tranche_doc_number + payment_date + abono:
**Documento completo:** `docs/FORMULAS_PARTIAL_PAYMENTS_SUPABASE.md` — verificado 21/21 filas ✅

```typescript
// Modo estándar (es_remate = false):
const pv_abono  = abono / Math.pow(1 + r, days_from_trade / 365)
const fv_abono  = pv_abono * Math.pow(1 + r, DT / 365)

// Modo remate (es_remate = true  ⟺  ABS(saldo_pv) < 500):
// pv_abono = saldo_ini_pv  →  fv_abono = saldo_ini_fv  →  abono = pv_abono * (1+r)^(d/365)

// saldo_ini_fv: fv_portion (primer abono) o saldo_fv del abono anterior
const saldo_fv = saldo_ini_fv - fv_abono
const saldo_pv = saldo_ini_pv - pv_abono
```

**Propiedad matemática clave:**
```
Σ fv_abono = fv_portion  ⟺  Σ pv_abono = pv_buyer_pricing
```
Si el tranche se cierra por abonos parciales, PV y FV cuadran automáticamente.

---

## REGLAS DE NEGOCIO CRÍTICAS

### Orden de INSERT obligatorio:
```
1. operations
2. docs
3. uso_disponibilidad             (SOLO si origen_inversion = 'REINVERSION')
4. tranches
5. sucapital.commission_entries   (1 fila por tranche)
6. sucapital.subledger_entries    (3 filas por tranche: GIRO_VENDEDOR + 2 GIRO_COMISION)
```

### Un tranche se cierra (Estado = CERRADO) cuando:
- Existe un registro en `full_payments`, O
- `ABS(saldo_pv_actual) < 500` ← tolerancia de $500

### Restricciones únicas:
- `full_payments.tranche_doc_number` es UNIQUE — solo un pago total por tranche
- Un tranche no puede estar en `full_payments` Y `partial_payments` simultáneamente

---

## ESTADO DEL PROYECTO

### Frentes cerrados — no reabrir:
- Arquitectura BD — `docs/ARQUITECTURA_SUPABASE.md` (12 tablas, 4 vistas, capa financiera, split corredores)
- Fórmulas TRANCHES — verificadas al centavo — `docs/FORMULAS_TRANCHES_SUPABASE.md`
- Fórmulas FULL_PAYMENTS — verificadas 14/14 filas — `docs/FORMULAS_FULL_PAYMENTS_SUPABASE.md`
- Fórmulas PARTIAL_PAYMENTS — verificadas 21/21 filas — `docs/FORMULAS_PARTIAL_PAYMENTS_SUPABASE.md`
  - Modo estándar y modo remate documentados; BE-7540/02 ("sobrante") resuelto
  - Invariante `Σ fv_abono = fv_portion` verificado en todos los tranches cerrados
- Contrato financiero — `docs/EXCEL_TO_SUPABASE_FINANCIAL_CONTRACT.md` (12 secciones, autoridad técnica)
- Modelo financiero STRUKTURA/SUCAPITAL — split comisiones, subledger, flujo de caja
- Propuesta SQL `proposals/sql/001_public_schema_proposal.sql` — 12 tablas + función split
- Propuesta SQL `proposals/sql/002_financial_layer_proposal.sql` — schema sucapital: 3 tablas + 2 views
- Gobernanza del repo — README.md, .gitignore, estructura triage/
- Propuesta SQL `proposals/sql/003_view_tranches_enriched_proposal.sql` — VIEW `tranches_enriched` + `vencimientos`
  - Columnas dinámicas: valor_actual, utilidad_devengada, saldo_fv/pv_actual, estado_tranche, dias_al_vencimiento
  - Estado CERRADO: full_payment existe O ABS(saldo_pv) < $500
- Sistema disponibilidad analizado — reglas verificadas contra Power Query M:
  - TODOS los ajustes afectan disponibilidad (incluyendo GMF); AFECTA_UTILIDAD solo filtra utilidad_ejecutada
  - GMF automático: pago * 0.004 cuando days_from_trade ≤ 40
  - Snapshot: TOTAL_DISPONIBLE = saldo_snp_anterior + pagos + abonos + SUM(todos los ajustes con signo)

### Frente activo — único abierto:
- **`proposals/sql/004_view_disponibilidad_por_comprador_proposal.sql`** — VIEW `disponibilidad_por_comprador`
  - saldo_disponible = total_disponible(snapshot activo) - SUM(usos del snapshot)
  - Movimientos post-corte como columna informacional
  - VIEW auxiliar `proximo_snapshot_preview` para pre-flight antes de nuevo corte
  - Depende de: 001 aprobado en triage

### Pendiente — no empezar sin avance en frente activo:
- Vista `pagos_consolidados` (full + partial por tranche) en `proposals/`
- Pre-flight validation script para seeder de 38 operaciones (Fase 0)
- RLS (Row Level Security) por corredor
- API Routes / Server Actions → van en `struktura-web-corporativa`, no aquí

---

## ARCHIVOS DE REFERENCIA

| Archivo | Descripción | Estado |
|---------|-------------|--------|
| `docs/ARQUITECTURA_SUPABASE.md` | Schema completo, 12 tablas, 4 vistas, capa financiera | Verificado |
| `docs/FORMULAS_TRANCHES_SUPABASE.md` | 27 columnas de TRANCHES, fórmulas verificadas al centavo | Verificado |
| `docs/FORMULAS_FULL_PAYMENTS_SUPABASE.md` | Fórmulas de pagos totales verificadas 14/14 filas | Verificado |
| `docs/FORMULAS_PARTIAL_PAYMENTS_SUPABASE.md` | Fórmulas de abonos parciales verificadas 21/21 filas (modo estándar + remate) | Verificado |
| `docs/EXCEL_TO_SUPABASE_FINANCIAL_CONTRACT.md` | Contrato técnico completo: 12 secciones, fórmulas canónicas, casos especiales, prohibiciones | Verificado |
| `proposals/sql/001_public_schema_proposal.sql` | Schema `public` — 12 tablas + función split | Propuesta |
| `proposals/sql/002_financial_layer_proposal.sql` | Schema `sucapital` — 3 tablas + 2 views | Propuesta |
| `proposals/sql/003_view_tranches_enriched_proposal.sql` | VIEWs tranches_enriched + vencimientos + índice soporte | Propuesta |
| `proposals/sql/004_view_disponibilidad_por_comprador_proposal.sql` | VIEWs disponibilidad_por_comprador + proximo_snapshot_preview + índices | Propuesta |
| `context/perfil_flujo_trabajo_claude.md` | Contexto del negocio y vocabulario | OK |

---

## NOTAS PARA AGENTES

1. **Leer siempre los docs en `/docs/` antes de proponer SQL** — contienen las fórmulas exactas verificadas contra el Excel real.
2. **No usar interés simple** — todas las fórmulas son interés compuesto: `PV * (1+r)^(t/365)`
3. **El INSERT de tranches va SIEMPRE después de operations y docs** — FK constraints lo exigen
4. **La tasa `buyer_rate_dec` es EA (Efectiva Anual)** — convertida de tasa de descuento mensual **anticipada** con `(1 - d)^(-12) - 1`. Nunca usar `d` directamente en FV/PV ni hacer `(1+d)^12-1`
5. **`saldo_cobertura` puede ser 0** si el pagador pagó en la fecha exacta de cobertura
6. **Partial payments encadenan**: cada abono usa el `saldo_fv` del abono anterior como `saldo_ini_fv`
7. **STRUKTURA no tiene schema en la BD** — solo administra información. Todo lo financiero va en `sucapital.*`
8. **Split de comisión**: llamar `public.get_commission_split_type(operation_number)` antes del INSERT de `sucapital.commission_entries` para determinar si aplica 60/40 o 50/50
9. **Proposals, no migraciones**: todo SQL va en `proposals/sql/` con sufijo `_proposal`. Nada se ejecuta desde este repo.
10. **NUMERIC(18,4)** para todos los montos en `sucapital.*`; **NUMERIC(18,2)** en `public.*`
11. **Disponibilidad — todos los ajustes cuentan**: `availability_adjustments` afecta disponibilidad sin filtrar por `tipo_ajuste` ni `afecta_utilidad`. Signo: RETIRO / TRASLADO_SALIDA = negativo, resto = positivo. `AFECTA_UTILIDAD` solo filtra `utilidad_ejecutada`.
12. **GMF automático**: al insertar `uso_disponibilidad`, calcular `gmf = monto_usado_pv * 0.004` si `days_from_trade <= 40`, si no `gmf = 0`. `days_from_trade = payment_date - trade_date` del tranche relacionado.
