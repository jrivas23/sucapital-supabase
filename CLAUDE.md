# SuCapital — Migración Supabase
**Empresa:** SuCapital / R&G Capital SAS  
**Proyecto:** Reemplazar el sistema Excel+Power Query por una aplicación web con Supabase (PostgreSQL)  
**Stack:** Next.js / TypeScript / Supabase  
**Fecha contexto:** 2026-04-22

---

## ⚠️ GOBERNANZA DE ESTE REPO (leer primero)

Este repo es de **arquitectura, documentación y propuestas**. No es el repo de la aplicación.

| Directorio | Propósito | ¿Editable por agentes? |
|---|---|---|
| `docs/` | Documentación operativa verificada | Sí, solo correcciones con evidencia |
| `proposals/sql/` | SQL propuesto, pendiente de triage | Sí, crear y editar libremente |
| `proposals/architecture/` | ADRs y decisiones de diseño | Sí |
| `triage/` | SQL aprobado listo para el repo de app | **Solo con aprobación humana explícita** |
| `context/` | Contexto de negocio para agentes | Solo lectura |

**Regla absoluta:** ningún archivo de `proposals/` ni `triage/` se ejecuta desde este repo. Las migraciones reales viven en `struktura-web-corporativa/supabase/migrations/`.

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
- pv_deal_pricing           → GIRO_VENDEDOR (al vendedor de la factura)
- commission × 0.60 (0.50)  → GIRO_COMISION_STRUKTURA
- commission × 0.40 (0.50)  → GIRO_COMISION_SUCAPITAL (a cuenta propia SUCAPITAL)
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

### Tipo de interés: COMPUESTO siempre
```
FV = PV × (1 + r)^(t/365)    ← NO usar interés simple
```

### TRANCHES — campos calculados al INSERT:
**Documento:** `docs/FORMULAS_TRANCHES_SUPABASE.md`

```typescript
// Conversión tasa de descuento mensual → EA
const i_mensual     = tasa_mensual_desc / (1 - tasa_mensual_desc)
const buyer_rate_dec = Math.pow(1 + i_mensual, 12) - 1

// Precios
const fv_portion        = fv_input  // o: pv_input * (1+r)^(days/365)
const pv_buyer_pricing  = fv_portion / Math.pow(1 + buyer_rate_dec, days_pricing/365)
const pv_deal_pricing   = fv_portion / Math.pow(1 + deal_rate_dec, days_pricing/365)
const commission_pricing = pv_buyer_pricing - pv_deal_pricing
```

### FULL_PAYMENTS — usuario ingresa solo tranche_doc_number + payment_date:
**Documento:** `docs/FORMULAS_FULL_PAYMENTS_SUPABASE.md`

```typescript
const days_from_trade  = differenceInDays(payment_date, trade_date)
const pv_settled       = tranche.pv_buyer_pricing
const payout_to_buyer  = pv_settled * Math.pow(1 + r, days_from_trade/365)
const dias_cobertura   = differenceInDays(f_cobertura, payment_date)
const saldo_cobertura  = payout_to_buyer * Math.pow(1 + r, dias_cobertura/365) - payout_to_buyer
```

### PARTIAL_PAYMENTS — usuario ingresa tranche_doc_number + payment_date + abono:
**Documento:** `docs/FORMULAS_PARTIAL_PAYMENTS_SUPABASE.md` ← **PENDIENTE DE GENERAR**

```typescript
const days_from_trade = differenceInDays(payment_date, trade_date)
const DT              = tranche.days_pricing
const pv_abono        = abono / Math.pow(1 + r, days_from_trade/365)
const fv_abono        = pv_abono * Math.pow(1 + r, DT/365)
// saldo_ini_fv: fv_portion (primer abono) o saldo_fv del abono anterior
const saldo_fv        = saldo_ini_fv - fv_abono
const saldo_pv        = saldo_ini_pv - pv_abono
```

**Propiedad matemática clave:**
```
ΣFV_ABONO = fv_portion  ⟺  ΣPV_ABONO = pv_buyer_pricing
```
Si el tranche se cierra por abonos parciales, PV y FV cuadran automáticamente.

---

## REGLAS DE NEGOCIO CRÍTICAS

### orden de INSERT obligatorio:
```
1. operations
2. docs
3. uso_disponibilidad         (SOLO si origen_inversion = 'REINVERSION')
4. tranches
5. sucapital.commission_entries  (1 fila por tranche)
6. sucapital.subledger_entries   (3 filas por tranche: GIRO_VENDEDOR + 2 GIRO_COMISION)
```

### Un tranche se cierra (Estado = CERRADO) cuando:
- Existe un registro en `full_payments`, O
- `ABS(saldo_pv_actual) < 500`  ← tolerancia de $500

### Restricciones únicas:
- `full_payments.tranche_doc_number` es UNIQUE — solo un pago total por tranche
- Un tranche no puede estar en `full_payments` Y `partial_payments` simultáneamente

### Valor Actual de un tranche (calculado dinámico, va en VIEW):
```typescript
// Caso 1: pago total registrado → Valor Actual = 0
// Caso 2: tiene abonos parciales → Valor Actual = saldo_fv del último abono,
//          proyectado a hoy: saldo_fv * (1+r)^((TODAY-last_payment_date)/365)
// Caso 3: sin pagos → pv_buyer_pricing * (1+r)^((TODAY-trade_date)/365)
```

---

## ESTADO DEL PROYECTO

### ✅ Documentado y verificado:
- Arquitectura completa de la BD (`docs/ARQUITECTURA_SUPABASE.md`) — incl. capa financiera y corredores
- Fórmulas de TRANCHES — todos los campos verificados al centavo (`docs/FORMULAS_TRANCHES_SUPABASE.md`)
- Fórmulas de FULL_PAYMENTS — verificadas 14/14 filas (`docs/FORMULAS_FULL_PAYMENTS_SUPABASE.md`)
- Fórmulas de PARTIAL_PAYMENTS — verificadas (casos BE-7586: days=9,14,26,40 cuadran al centavo)
- Lógica VBA macro → TypeScript (en ARQUITECTURA_SUPABASE.md)
- Modelo financiero STRUKTURA/SUCAPITAL — split comisiones, subledger, flujo de caja
- Migration `001_public_schema.sql` — 12 tablas + función helper split
- Migration `002_financial_layer.sql` — schema `sucapital` (3 tablas + 2 views)

### 🔄 En proceso:
- `docs/FORMULAS_PARTIAL_PAYMENTS_SUPABASE.md` — fórmulas verificadas, falta el documento formal

### ❌ Pendiente:
- `docs/FORMULAS_PARTIAL_PAYMENTS_SUPABASE.md` — necesita CSV/export de partial.PAYMENTS del Excel
- Caso "sobrante" BE-7540/02 — patrón especial donde se abona valor fijo y se calcula FV al revés
- API Routes / Server Actions en Next.js
- Vistas SQL completas (tranches_enriched, disponibilidad_por_comprador)
- Dashboard de disponibilidad por comprador
- RLS (Row Level Security) por corredor

---

## ARCHIVOS DE REFERENCIA

| Archivo | Descripción | Estado |
|---------|-------------|--------|
| `docs/ARQUITECTURA_SUPABASE.md` | Schema completo, 12 tablas, 4 vistas, capa financiera, TypeScript | ✅ Verificado |
| `docs/FORMULAS_TRANCHES_SUPABASE.md` | 27 columnas de TRANCHES, fórmulas verificadas al centavo | ✅ Verificado |
| `docs/FORMULAS_FULL_PAYMENTS_SUPABASE.md` | Fórmulas de pagos totales verificadas 14/14 filas | ✅ Verificado |
| `docs/FORMULAS_PARTIAL_PAYMENTS_SUPABASE.md` | Fórmulas de abonos parciales | ❌ Pendiente |
| `proposals/sql/001_public_schema_proposal.sql` | Schema `public` — 12 tablas + función split | 🔄 Propuesta |
| `proposals/sql/002_financial_layer_proposal.sql` | Schema `sucapital` — 3 tablas + 2 views | 🔄 Propuesta |
| `context/perfil_flujo_trabajo_claude.md` | Contexto del negocio y vocabulario | ✅ |

---

## NOTAS PARA CLAUDE CODE

1. **Leer siempre los docs en `/docs/` antes de implementar** — contienen las fórmulas exactas verificadas numéricamente contra el Excel real.
2. **No usar interés simple** — todas las fórmulas son interés compuesto: `PV * (1+r)^(t/365)`
3. **El INSERT de tranches va SIEMPRE después de operations y docs** — FK constraints lo exigen
4. **La tasa `buyer_rate_dec` es EA (Efectiva Anual)** — viene convertida de tasa de descuento mensual
5. **`saldo_cobertura` puede ser 0** si el pagador pagó en la fecha exacta de cobertura
6. **Partial payments encadenan**: cada abono usa el `saldo_fv` del abono anterior como `saldo_ini_fv`
7. **STRUKTURA no tiene schema en la BD** — solo administra información. Todo lo financiero va en `sucapital.*`
8. **Split de comisión**: llamar `public.get_commission_split_type(operation_number)` antes del INSERT de `sucapital.commission_entries` para determinar si aplica 60/40 o 50/50
9. **Migraciones**: ejecutar `001_public_schema.sql` antes de `002_financial_layer.sql` (FK de `sucapital` hacia `public`)
10. **NUMERIC(18,4)** para todos los montos en `sucapital.*`; **NUMERIC(18,2)** en `public.*`
