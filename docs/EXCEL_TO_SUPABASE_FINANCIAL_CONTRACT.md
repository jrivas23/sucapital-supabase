# EXCEL TO SUPABASE — FINANCIAL CONTRACT
**Sistema:** SuCapital / Struktura — Factoring (Compra de cartera al descuento)
**Fuente:** Registro_Operaciones_Template_PowerQuery.xlsx (verificado al centavo)
**Propósito:** Contrato técnico inamovible para migraciones, agentes y desarrolladores.
**Fecha:** 2026-04-28
**Versión:** 1.3

### Universo oficial de migración — V2 clean (2026-04-28)

| Entidad | Filas oficiales | Fuente |
|---|---|---|
| operations | 45 | `Registro_Operaciones_Template_PowerQuery.xlsx` hoja OPERATIONS |
| docs | 98 | hoja DOCS |
| tranches | 175 | hoja TRANCHES |
| full_payments | 21 | hoja full.PAYMENTS |
| partial_payments | 21 | hoja partial.PAYMENTS |
| tranches_enriched (referencia) | 175 | `proposals/sql/fixtures_v2_clean/tranches_enriched_reference_workbook_v2.csv` |

**Validación cruzada Codex:** `proposals/sql/037_tranches_enriched_v2_dev_persistent_run_report.md` confirma PASS total (0 missing, 0 extra, 0 mismatches) sobre DEV persistente con 175 rows de `tranches_enriched`. Este contrato considera esa validación como evidencia de correctitud del universo V2.

> Cualquier referencia en este documento a universos anteriores (20 ops / 86 tranches / 38 tranches de Fase 0) es validación previa o subconjunto legacy. El universo oficial para el seeder es **45 ops / 175 tranches**.

> Este documento es la referencia de autoridad para cualquier implementación.
> Si existe contradicción entre este documento y cualquier otro, este tiene precedencia.
> No modificar sin verificación numérica contra el Excel fuente.

---

## 1. COLUMNAS FUENTE DEL EXCEL → EQUIVALENTE EN SUPABASE

### Tabla: TRANCHES

| Col Excel | Nombre Excel | Tipo en Excel | Tabla Supabase | Columna Supabase | Tipo |
|---|---|---|---|---|---|
| A | operation_number | Macro inserta | `tranches` | `operation_number` | INT, FK → operations |
| B | doc_number_original | Macro inserta | `tranches` | `doc_number_original` | TEXT, FK → docs |
| C | row_seq | Macro inserta | `tranches` | `row_seq` | INT |
| D | split_count | Macro inserta | `tranches` | `split_count` | INT |
| E | tranche_index | Macro inserta | `tranches` | `tranche_index` | INT |
| F | tranche_doc_number | Macro inserta | `tranches` | `tranche_doc_number` | TEXT, PK |
| G | buyer_tax_id | Macro inserta | `tranches` | `buyer_tax_id` | BIGINT, FK → counterparties |
| H | buyer_rate_annual_pct | Macro inserta | `tranches` | `buyer_rate_annual_pct` | NUMERIC(6,2) |
| I | allocation_basis | Macro inserta (hardcode "FV") | `tranches` | `allocation_basis` | VARCHAR(2) |
| J | pv_input | Macro inserta (vacío en práctica) | `tranches` | `pv_input` | NUMERIC(18,2), nullable |
| K | fv_input | Macro inserta | `tranches` | `fv_input` | NUMERIC(18,2) |
| L | trade_date | Macro inserta | `tranches` | `trade_date` | DATE |
| M | max_payment_date | Macro inserta | `tranches` | `max_payment_date` | DATE |
| N | days_pricing | FÓRMULA | `tranches` | `days_pricing` | INT, GENERATED ALWAYS |
| O | buyer_rate_dec | FÓRMULA | `tranches` | `buyer_rate_dec` | NUMERIC(10,8), GENERATED ALWAYS |
| P | deal_rate_annual_dec | FÓRMULA (LOOKUP a OPERATIONS) | `tranches` | `deal_rate_annual_dec` | NUMERIC(10,8), calculado al INSERT |
| Q | fv_portion | FÓRMULA | `tranches` | `fv_portion` | NUMERIC(18,2), GENERATED ALWAYS |
| R | pv_buyer_pricing | FÓRMULA | `tranches` | `pv_buyer_pricing` | NUMERIC(18,4), GENERATED ALWAYS |
| S | pv_deal_pricing | FÓRMULA | `tranches` | `pv_deal_pricing` | NUMERIC(18,4), calculado al INSERT |
| T | commission_pricing | FÓRMULA | `tranches` | `commission_pricing` | NUMERIC(18,4), calculado al INSERT |
| U | dup_buyer_check | FÓRMULA (validación) | — | CHECK CONSTRAINT | No se almacena |
| V | origen_inversion | FÓRMULA (LOOKUP) | `tranches` | `origen_inversion` | TEXT, calculado al INSERT |
| W | uso_id_ref | FÓRMULA (LOOKUP) | `tranches` | `uso_id_ref` | TEXT, FK nullable |
| X | Valor Actual | FÓRMULA dinámica | VIEW | `valor_actual` | Calculado en VIEW (cambia diario) |
| Y | Saldo PV Actual | FÓRMULA dinámica | VIEW | `saldo_pv_actual` | Calculado en VIEW |
| Z | Estado Tranche | FÓRMULA dinámica | VIEW | `estado_tranche` | Calculado en VIEW |
| AA | Saldo FV Actual | FÓRMULA dinámica | VIEW | `saldo_fv_actual` | Calculado en VIEW |

### Tabla: full.PAYMENTS

| Col Excel | Nombre Excel | ¿Usuario ingresa? | Columna Supabase | Tipo |
|---|---|---|---|---|
| A | operation_number | NO — lookup | `operation_number` | Calcular al INSERT |
| B | tranche_doc_number | **SÍ** | `tranche_doc_number` | PK, UNIQUE |
| C | payment_date | **SÍ** | `payment_date` | DATE |
| D | f_cobertura | NO — doble lookup | `f_cobertura` | Calcular al INSERT |
| E | pv_settled | NO — lookup | `pv_settled` | Calcular al INSERT |
| F | days_from_trade | NO — fórmula | `days_from_trade` | Calcular al INSERT |
| G | buyer_rate_dec | NO — lookup | `buyer_rate_dec` | Calcular al INSERT |
| H | payout_to_buyer | NO — fórmula | `payout_to_buyer` | Calcular al INSERT |
| I | saldo_cobertura | NO — fórmula | `saldo_cobertura` | Calcular al INSERT |
| J | notes | Opcional | `notes` | TEXT nullable |

**El usuario solo ingresa 2 campos: `tranche_doc_number` + `payment_date`. Todo lo demás se deriva.**

### Tabla: partial.PAYMENTS

| Col Excel | Nombre Excel | ¿Usuario ingresa? | Columna Supabase | Tipo |
|---|---|---|---|---|
| B | tranche_doc_number | **SÍ** | `tranche_doc_number` | FK → tranches |
| C | payment_date | **SÍ** | `payment_date` | DATE |
| H | abono | **SÍ** | `abono` | NUMERIC(18,2) |
| D | saldo_ini_fv | NO — encadenado | `saldo_ini_fv` | Calcular al INSERT |
| E | saldo_ini_pv | NO — encadenado | `saldo_ini_pv` | Calcular al INSERT |
| F | days_from_trade | NO — fórmula | `days_from_trade` | Calcular al INSERT |
| J | pv_abono | NO — fórmula | `pv_abono` | Calcular al INSERT |
| K | DIAS_TRANCHE | NO — lookup | (usar `days_pricing` del tranche) | Calcular al INSERT |
| L | fv_abono | NO — fórmula | `fv_abono` | Calcular al INSERT |
| M | saldo_fv_factura | NO — fórmula | `saldo_fv` | Calcular al INSERT |
| N | saldo_pv | NO — fórmula | `saldo_pv` | Calcular al INSERT |
| O | vr_actual_saldo | NO — dinámica | (en VIEW) | Calcular en VIEW (cambia diario) |

**El usuario ingresa 3 campos: `tranche_doc_number` + `payment_date` + `abono`.**

---

## 2. FÓRMULAS EXACTAS

### 2.1 Conversión de tasa

El sistema maneja **dos tasas completamente distintas** con naturaleza y conversión diferentes. Nunca deben mezclarse.

#### deal_discount_monthly_pct → deal_rate_annual_ea (OPERATIONS)

`deal_discount_monthly_pct` es una **tasa de descuento mensual anticipada**: se cobra sobre el FV al inicio del período. Requiere conversión a EA.

```
d = deal_discount_monthly_pct / 100          ← dato de entrada en OPERATIONS
deal_rate_annual_ea = (1 - d)^(-12) - 1      ← fórmula Excel: =(1-E/100)^(-12)-1
```

**Fórmula fuente Excel verificada** — columna F de la hoja OPERATIONS, presente en las **45 operaciones** del universo V2 clean:
```
=(1-E2/100)^(-12)-1
```

Valores reales confirmados al centavo:

| op | deal_discount_monthly_pct | d | deal_rate_annual_ea calculada | almacenada | diff |
|---|---|---|---|---|---|
| 1, 6, 10, 18 | 2.00% | 0.0200 | 0.27434521242337717 | 0.27434521242337717 | < 1e-15 |
| 2, 3, 5, 7-9, 11-13, 15-17, 19-20 | 1.80% | 0.0180 | 0.24354683515913210 | 0.24354683515913210 | 0.00 |
| 4, 14 | 1.90% | 0.0190 | 0.25884399179192720 | 0.25884399179192720 | < 1e-15 |
| 19 | 1.85% | 0.0185 | 0.25117008714161027 | 0.25117008714161027 | 0.00 |

**Regla de migración — al INSERT de OPERATION:**
```
d = deal_discount_monthly_pct / 100
deal_rate_annual_ea = (1 - d)^(-12) - 1
ASSERT ABS(calculado - excel_stored) < 1e-8   ← obligatorio; no aceptar silenciosamente
```

#### buyer_rate_annual_pct → buyer_rate_dec (TRANCHES)

`buyer_rate_annual_pct` ya viene expresado como **tasa efectiva anual directa** — no es tasa de descuento, no requiere conversión anticipada. Solo se divide por 100.

```
buyer_rate_dec = buyer_rate_annual_pct / 100   ← GENERATED ALWAYS en Supabase
```

**Verificación exhaustiva V2:** los 175/175 tranches cumplen `ABS(buyer_rate_dec − buyer_rate_annual_pct/100) < 1e-10`. El universo V2 tiene **5 valores distintos** de `buyer_rate_annual_pct`:

| buyer_rate_annual_pct | buyer_rate_dec | Compradores |
|---|---|---|
| 16.0% | 0.16 | Edwin Novoa |
| 16.5% | 0.165 | Edwin Novoa |
| 17.0% | 0.17 | ALEX EDGARDO SANCHEZ BERMUDEZ |
| 18.0% | 0.18 | Jimmy Ramon Naranjo, Juan Fernando Rivas, Martha Lucia Ramirez de Rivas, R&G CAPITAL SAS, CAPITALES DE INVERSIONES S.A.S |
| 20.0% | 0.20 | Juan Fernando Rivas (tranches FE-644/01, ops 35) |

> **Nota:** el universo legacy (86 tranches) solo tenía `18%`. En V2, JF tiene tranches al 20% y hay tres nuevos compradores con tasas 16%, 16.5% y 17%. El sistema los maneja igual — solo cambia el valor de `buyer_rate_dec` en cada tranche. No hay lógica especial por rango de tasa.

**Prohibición crítica:** nunca aplicar `(1 - d)^(-12) - 1` a `buyer_rate_annual_pct`. Esa conversión solo aplica a `deal_discount_monthly_pct`.

#### Separación de tasas — regla de oro

```
deal_rate_annual_ea  →  SOLO pv_deal_pricing y commission_pricing
buyer_rate_dec       →  TODO LO DEMÁS (ver Sección 12)
```

Las dos tasas son siempre distintas en todos los tranches existentes (`deal_rate > buyer_rate` → `commission_pricing > 0` en **175/175 casos** del universo V2 clean). Verificado incluso para los tranches con tasas atípicas (16%, 16.5%, 17%, 20%) — en todos la `deal_rate_annual_ea` supera la `buyer_rate_dec`.

### 2.2 Campos de pricing (TRANCHES)

```
days_pricing     = max_payment_date - trade_date

fv_portion       = fv_input   (siempre FV en el sistema actual)

pv_buyer_pricing = fv_portion / (1 + buyer_rate_dec)^(days_pricing / 365)

pv_deal_pricing  = fv_portion / (1 + deal_rate_annual_ea)^(days_pricing / 365)

commission_pricing = pv_buyer_pricing - pv_deal_pricing
```

### 2.3 Valor Actual dinámico en VIEW (TRANCHES cols X, Y, Z, AA)

`valor_actual` es un campo **informativo** — muestra cuánto vale hoy el capital invertido incluyendo rendimiento acumulado. No determina el pago final ni modifica ningún flujo económico. El evento real que cuenta es el pago, abono o cierre efectivo.

#### Fórmula canónica Supabase — interés compuesto (decisión directiva 2026-04-28)

```sql
-- Caso 1: tranche tiene full_payment
valor_actual    = 0
saldo_pv_actual = 0
saldo_fv_actual = 0
estado_tranche  = 'CERRADO'

-- Caso 2: tranche tiene partial_payments
valor_actual    = saldo_fv_ultimo * (1 + buyer_rate_dec)^((as_of_date - fecha_ultimo_abono) / 365)
saldo_pv_actual = saldo_pv del último abono
saldo_fv_actual = saldo_fv_factura del último abono
estado_tranche  = 'CERRADO' si ABS(saldo_pv_actual) < 500, si no 'ACTIVO'

-- Caso 3: sin ningún pago
valor_actual    = pv_buyer_pricing * (1 + buyer_rate_dec)^((as_of_date - trade_date) / 365)
saldo_pv_actual = pv_buyer_pricing
saldo_fv_actual = fv_input
estado_tranche  = 'ACTIVO'
```

`as_of_date` = `CURRENT_DATE` en PostgreSQL. Nunca hardcodear.

#### Fórmula legacy Excel — interés simple (solo auditoría / conciliación)

El Excel original usa interés **simple** para el Caso 3 (tranche sin ningún pago):

```
valor_actual_excel_legacy = pv_buyer_pricing * (1 + buyer_rate_dec * (HOY - trade_date) / 365)
```

Fórmula fuente verificada en tabla `tbl_tranches`, columna `Valor Actual`:
```
=IF(COUNTIF('full.PAYMENTS'!B:B,F2)>0, 0,
   IF(COUNTIF('partial.PAYMENTS'!B:B,F2)>0,
      LOOKUP(2,1/('partial.PAYMENTS'!B:B=F2),'partial.PAYMENTS'!O:O),
      R2*(1+O2*((TODAY()-L2)/365))))   ← ⚠ simple: 1 + r*t/365
```

La fórmula simple es una inconsistencia interna del Excel: todos los demás cálculos del mismo libro (payout_to_buyer, pv_abono, fv_abono, vr_actual_saldo) usan interés compuesto vía las funciones FV/PV de Excel. El impacto numérico para plazos típicos (30–90 días) es de $10K–$60K por tranche.

**Decisión:** Supabase usa compuesto en todos los casos. La fórmula simple no se perpetúa como lógica operativa. No se corrigen pagos históricos ni saldos cerrados por esta diferencia (valor_actual era informativo en el Excel también).

### 2.4 Full payments

```
f_cobertura     = docs.cobertura  (= expected_payment_date + 7 días)
pv_settled      = tranche.pv_buyer_pricing   (siempre 100% del capital)
days_from_trade = payment_date - trade_date
payout_to_buyer = pv_settled * (1 + buyer_rate_dec)^(days_from_trade / 365)
dias_cobertura  = f_cobertura - payment_date
saldo_cobertura = payout_to_buyer * (1 + buyer_rate_dec)^(dias_cobertura / 365) - payout_to_buyer
```

### 2.5 Partial payments (cadena encadenada)

```
-- Por cada abono, en orden de seq:
days_from_trade = payment_date - trade_date

pv_abono        = abono / (1 + buyer_rate_dec)^(days_from_trade / 365)
fv_abono        = pv_abono * (1 + buyer_rate_dec)^(days_pricing / 365)

saldo_ini_fv    = fv_input              (si seq = 1)
                = saldo_fv del abono anterior  (si seq > 1)

saldo_ini_pv    = pv_buyer_pricing      (si seq = 1)
                = saldo_pv del abono anterior  (si seq > 1)

saldo_fv        = saldo_ini_fv - fv_abono
saldo_pv        = saldo_ini_pv - pv_abono
```

**Invariante matemática:**
```
Σ fv_abono = fv_portion   ⟺   Σ pv_abono = pv_buyer_pricing
```
Si los abonos cierran el tranche, PV y FV cuadran automáticamente. No requiere reconciliación separada.

### 2.6 GMF en ajustes de disponibilidad (availability_adjustments)

El GMF se registra como un ajuste de disponibilidad (`concepto = 'GMF'`, `afecta_utilidad = true`) cuando el pago se realiza dentro de los **40 días** desde la fecha de negociación (`days_from_trade < 40`, estrictamente menor).

**Regla para full payments:**
```
si days_from_trade < 40:
  gmf_ajuste = payout_to_buyer × 0.004
  → registrar 1 entrada en availability_adjustments
si days_from_trade >= 40:
  → no registrar GMF
```

**Regla para partial payments:**
```
si days_from_trade < 40:
  gmf_ajuste = abono_cash × 0.004    ← SIEMPRE sobre el efectivo recibido (abono)
  → registrar 1 entrada en availability_adjustments por evento de abono
si days_from_trade >= 40:
  → no registrar GMF para ese abono
```

**Regla de registro:** cada evento de abono genera su propia entrada independiente. No agrupar abonos de distintas fechas en un solo ajuste.

**Base del GMF en partial payments:** siempre `abono_cash` (el campo `abono` de la tabla `partial_payments`). Nunca `fv_abono`. El GMF grava el efectivo recibido, no el equivalente FV del abono.

---

## 3. CAMPOS CALCULADOS

Campos que **siempre se calculan** — nunca se reciben del usuario ni se copian del Excel:

| Campo | Tabla | Cuándo se calcula | Fórmula |
|---|---|---|---|
| `days_pricing` | tranches | GENERATED ALWAYS | `max_payment_date - trade_date` |
| `buyer_rate_dec` | tranches | GENERATED ALWAYS | `buyer_rate_annual_pct / 100` |
| `fv_portion` | tranches | GENERATED ALWAYS | `fv_input` |
| `pv_buyer_pricing` | tranches | GENERATED ALWAYS | `fv_input / (1+r)^(days/365)` |
| `deal_rate_annual_ea` | operations | Al INSERT de operation | `(1-d)^(-12) - 1` |
| `pv_deal_pricing` | tranches | Al INSERT de tranche | `fv_input / (1+deal_r)^(days/365)` |
| `commission_pricing` | tranches | Al INSERT de tranche | `pv_buyer_pricing - pv_deal_pricing` |
| `f_cobertura` | docs | Al INSERT de doc | `expected_payment_date + 7 días` |
| `pv_settled` | full_payments | Al INSERT | `tranche.pv_buyer_pricing` |
| `days_from_trade` | full_payments / partial_payments | Al INSERT | `payment_date - trade_date` |
| `payout_to_buyer` | full_payments | Al INSERT | `pv_settled * (1+r)^(days/365)` |
| `saldo_cobertura` | full_payments | Al INSERT | `payout_to_buyer * (1+r)^(dias_cob/365) - payout_to_buyer` |
| `pv_abono` | partial_payments | Al INSERT | `abono / (1+r)^(days/365)` |
| `fv_abono` | partial_payments | Al INSERT | `pv_abono * (1+r)^(days_pricing/365)` |
| `saldo_fv` | partial_payments | Al INSERT | `saldo_ini_fv - fv_abono` |
| `saldo_pv` | partial_payments | Al INSERT | `saldo_ini_pv - pv_abono` |
| `valor_actual` | VIEW | En consulta (cambia diario) | Ver sección 2.3 |
| `vr_actual_saldo` | VIEW | En consulta (cambia diario) | `saldo_fv * (1+r)^((HOY-pmt_date)/365)` |
| `estado_tranche` | VIEW | En consulta | Ver sección 2.3 |

---

## 4. CAMPOS QUE VIENEN COMO OVERRIDE / MANUAL

Campos que en el Excel tienen fórmula pero que en algún caso concreto fueron editados manualmente. Supabase los calcula siempre con fórmula y no replica el override.

| Campo | Caso | Valor hardcoded en Excel | Comportamiento en Supabase |
|---|---|---|---|
| `saldo_cobertura` | BE-7608/01 | 52,797.58 (editado a mano) | Se calcula con la fórmula estándar. El valor histórico del Excel se acepta como dato de seeder, no como regla. |

**Regla:** si durante la migración histórica un override produce diferencia < $100 frente a la fórmula, se acepta el calculado. Si la diferencia es mayor, escalar para revisión humana antes de insertar.

---

## 5. CAMPOS QUE NO DEBEN RECALCULARSE

Una vez insertados, estos campos son **inmutables**. Representan el acuerdo económico al momento de la operación y el encadenamiento histórico. Recalcularlos después rompe trazabilidad.

| Campo | Tabla | Por qué no recalcular |
|---|---|---|
| `deal_discount_monthly_pct` | operations | Dato de entrada. Define la rentabilidad del deal negociada con el vendedor/payer. No se reconstruye a partir de `deal_rate_annual_ea`. |
| `deal_rate_annual_ea` | operations | Calculado al INSERT con `(1-d)^(-12)-1`. Representa el acuerdo con el payer en esa fecha. Inalterable. |
| `buyer_rate_annual_pct` | tranches | Tasa pactada con el comprador al momento del tranche. Puede variar por operación; nunca reutilizar la de una operación anterior sin verificar. |
| `buyer_rate_dec` | tranches | GENERATED ALWAYS: `buyer_rate_annual_pct / 100`. Consecuencia directa. |
| `pv_buyer_pricing` | tranches | Precio pactado con el comprador. Base de toda la cadena de pagos. Inalterable post-INSERT. |
| `pv_deal_pricing` | tranches | Precio del deal. Define `commission_pricing`. Inalterable post-INSERT. |
| `commission_pricing` | tranches | Comisión ya girada el día de la operación. No se recalcula aunque la factura se pague tarde. |
| `pv_settled` | full_payments | Siempre = `pv_buyer_pricing` del tranche. No cambia. |
| `fv_abono` | partial_payments | Equivalente FV del abono. Define el saldo encadenado. Modificarlo rompe todos los abonos siguientes. |
| `saldo_ini_fv` / `saldo_ini_pv` | partial_payments | Punto de partida del encadenamiento. Recalcularlos invalida todos los abonos posteriores. |

---

## 6. REGLAS DE FECHA DE CORTE

| Fecha | Definición | Fuente | Cálculo |
|---|---|---|---|
| `trade_date` | Fecha de negociación de la operación | Ingresada por usuario en hoja "operacion" | No se calcula — dato de entrada |
| `max_payment_date` | Fecha máxima de pago del tranche (usado para pricing) | Ingresada por usuario | No se calcula — dato de entrada |
| `expected_payment_date` | Fecha en que se espera que el pagador pague | Ingresada en hoja DOCUMENTOS | No se calcula — dato de entrada |
| `cobertura` | Fecha límite de cobertura del documento | Calculada al cargar el doc | `expected_payment_date + 7 días` — siempre 7, sin excepciones |
| `payment_date` | Fecha real en que pagó el pagador | Ingresada por usuario al registrar pago | No se calcula — dato de entrada |
| `days_pricing` | Días del plazo de pricing | Calculado | `max_payment_date - trade_date` |
| `days_from_trade` | Días desde trade hasta pago real | Calculado al INSERT de pagos | `payment_date - trade_date` |
| `dias_cobertura` | Días entre pago real y cobertura | Calculado al INSERT de full_payment | `f_cobertura - payment_date` |
| HOY en VIEW | Fecha dinámica para Valor Actual | PostgreSQL `CURRENT_DATE` | Cambia cada día — nunca hardcodear |

**Regla de base de cálculo:** siempre 365 días. Nunca 360. Nunca 30/360. El denominador es `t / 365` sin excepción.

---

## 7. REGLAS DE TASA — CONVERSIÓN Y SEPARACIÓN

### 7.1 Tasa anticipada: deal_discount_monthly_pct

`deal_discount_monthly_pct` es una **tasa de descuento mensual anticipada**: se cobra sobre el FV al inicio del período, no sobre el capital al final. Requiere conversión a EA antes de usarse en cualquier fórmula financiera.

**Conversión canónica:**
```
d   = deal_discount_monthly_pct / 100
EA  = (1 - d)^(-12) - 1
```

**Demostración de equivalencia con la forma de dos pasos:**
```
i_mensual_vencida = d / (1 - d)         ← conversión anticipada → vencida
EA = (1 + i_m)^12 - 1
   = (1 + d/(1-d))^12 - 1
   = (1/(1-d))^12 - 1
   = (1 - d)^(-12) - 1   ✓
```

Ambas formas son equivalentes. La forma canónica es `(1 - d)^(-12) - 1` (una sola operación).

**Fórmula fuente Excel (OPERATIONS col F):** `=(1-E/100)^(-12)-1` — verificada en las **45 operaciones** del universo V2 clean. Sin excepción.

### 7.2 Tasa EA directa: buyer_rate_annual_pct

`buyer_rate_annual_pct` ya viene expresado como tasa efectiva anual. **No es tasa de descuento.** Solo se divide por 100. No necesita la conversión anticipada.

```
buyer_rate_dec = buyer_rate_annual_pct / 100
```

Aplicar `(1 - d)^(-12) - 1` a `buyer_rate_annual_pct` es un error: produciría una tasa ~35% cuando corresponde 18%.

### 7.3 Separación estricta de tasas

Las dos tasas nunca deben cruzarse en un mismo cálculo:

| Tasa | Naturaleza | Se usa SOLO para |
|---|---|---|
| `deal_rate_annual_ea` | Rentabilidad del deal (para SuCapital) | `pv_deal_pricing`, `commission_pricing` |
| `buyer_rate_dec` | Rendimiento del comprador | Todo lo demás — ver Sección 12 |

**Guardrail de bloqueo:** si cualquier agente, SQL candidate, seeder o Server Action usa `deal_rate_annual_ea` para calcular `payout_to_buyer`, `pv_abono`, `fv_abono`, `valor_actual`, `remate` o utilidad del comprador → detener ejecución y escalar a revisión humana.

**Guardrail inverso:** si usa `buyer_rate_dec` para `pv_deal_pricing` o `commission_pricing` → ídem.

---

## 8. FÓRMULAS PROHIBIDAS

Las siguientes fórmulas están explícitamente prohibidas. Su uso produce valores incorrectos que pasan desapercibidos porque parecen razonables.

| Fórmula prohibida | Por qué está prohibida | Fórmula correcta |
|---|---|---|
| `(1 + d)^12 - 1` para `deal_discount_monthly_pct` | Trata la tasa anticipada como vencida mensual. Subestima el EA (da ~26.8% en lugar de ~27.4% para d=2%). **Regla de bloqueo:** si aparece en cualquier agente, SQL, seeder o Server Action → detener y escalar. | `(1 - d)^(-12) - 1` |
| `(1 - d)^(-12) - 1` aplicado a `buyer_rate_annual_pct` | `buyer_rate_annual_pct` ya es EA directa, no tasa de descuento. Aplicarle la conversión anticipada produce ~35% en lugar de 18%. | `buyer_rate_annual_pct / 100` |
| `deal_rate_annual_ea` para payout, pv_abono, fv_abono, valor_actual, remate o utilidad del comprador | `deal_rate_annual_ea` es la tasa del deal (SuCapital), no la tasa del comprador. Usar deal_rate inflaría los pagos al comprador. **Regla de bloqueo.** | Usar `buyer_rate_dec` para todos los flujos del comprador |
| `buyer_rate_dec` para `pv_deal_pricing` o `commission_pricing` | La comisión se calcula sobre la diferencia entre la tasa deal y la tasa buyer. Usar buyer_rate haría commission = 0. **Regla de bloqueo.** | Usar `deal_rate_annual_ea` solo para deal pricing |
| `PV * (1 + r * t/365)` | Interés simple — el sistema usa siempre compuesto en todos los flujos. La fórmula simple del Excel legacy en `Valor Actual` (Caso 3 sin pago) es una inconsistencia — Supabase usa compuesto. | `PV * (1 + r)^(t/365)` |
| `FV * r * t/365` | Interés simple sobre FV. | `FV / (1 + r)^(t/365)` para obtener PV |
| `pv_buyer_pricing` como monto de retorno al comprador | El retorno real incluye los días transcurridos. PV y payout_to_buyer son distintos. | `pv_settled * (1 + r)^(days_from_trade/365)` |
| `fv_input * r * t / 365` | Interés simple para calcular rendimiento. | `pv_buyer_pricing * (1+r)^(t/365) - pv_buyer_pricing` |
| Denominar en base 360 | El sistema usa 365 días. | Siempre `t / 365` |
| Recalcular `pv_buyer_pricing` al momento de un pago | Es el precio pactado, no el valor actual. Son cosas distintas. | Usar el valor almacenado en la tabla. |
| `fv_abono × 0.004` como base de GMF en abonos parciales | El GMF grava el efectivo recibido, no el equivalente FV. Usar `fv_abono` sobreestima el GMF porque `fv_abono > abono_cash` siempre. | `abono_cash × 0.004` (cuando `days_from_trade < 40`) |

---

## 9. CASOS ESPECIALES CONOCIDOS

### Caso 1 — BE-7608/01: saldo_cobertura hardcodeado
- **Situación:** El valor de `saldo_cobertura` fue editado manualmente en Excel (52,797.58). La fórmula estándar produce un valor levemente distinto.
- **Decisión:** En Supabase se calcula siempre con la fórmula. Durante la migración histórica se acepta el valor del Excel si la diferencia es < $100.
- **Estado:** Documentado — no es un error de fórmula sino una corrección histórica.

### Caso 2 — BE-7586: operación corregida de op=2 a op=3
- **Situación:** En el Excel, BE-7586 tenía almacenado `operation_number=2` por error. El correcto es `operation_number=3`.
- **Impacto:** Con op=2, `trade_date=2026-02-28` → `days_from_trade=13`. Con op=3, `trade_date=2026-03-04` → `days_from_trade=9`. Los 4 abonos verificados usan op=3: días=9, 14, 26, 40.
- **Decisión:** Al migrar, usar `operation_number=3` para BE-7586. El valor del Excel (op=2) fue un error de ingreso.

### Caso 3 — BE-7540/02: patrón "sobrante" / modo remate
- **Situación:** El abono de cierre no se ingresa como efectivo sino como `pv_abono = saldo_ini_pv`. El sistema deriva `fv_abono = saldo_ini_fv` y calcula el efectivo resultante.
- **Estado:** ✅ **RESUELTO Y FORMALIZADO** en `docs/FORMULAS_PARTIAL_PAYMENTS_SUPABASE.md`.
- **Fórmula modo remate:**
  ```typescript
  pv_abono    = saldo_ini_pv                                         // entrada
  fv_abono    = saldo_ini_fv                                         // consecuencia directa
  abono_final = pv_abono * Math.pow(1 + r, days_from_trade / 365)   // efectivo derivado
  saldo_fv    = 0  ;  saldo_pv = 0
  ```
- **Es la misma fórmula estándar** aplicada con `pv_abono` como punto de entrada en lugar del efectivo.
- **Invariante garantizado:** `Σ fv_abono = fv_portion` — el remate cierra el tranche exactamente.
- **Trigger en la app:** `es_remate = true` (flag explícito) o automático cuando `ABS(saldo_pv) < 500`.

### Caso 4 — saldo_cobertura = 0
- **Situación:** Ocurre cuando el pagador paga exactamente en la fecha de cobertura (`dias_cobertura = 0`).
- **Es correcto** — no es un error. `payout_to_buyer * (1+r)^0 - payout_to_buyer = 0`.

### Caso 5 — tranches con origen_inversion = REINVERSION
- **Situación:** El tranche usa disponibilidad de un snapshot previo del comprador.
- **Restricción de INSERT:** `uso_disponibilidad` y `snapshots_disponibilidad` deben existir antes del INSERT del tranche.
- **Estado:** Identificar cuántos de los **175 tranches V2** son REINVERSION antes del seeder. (Referencia anterior a "38 tranches" correspondía a un subconjunto legacy — universo oficial es 175.)

### Caso 6 — GMF Jimmy: falso exceso $1,061,615.43 en INFORME_GMF

- **Situación:** El INFORME_GMF generado antes de SNP-008 mostraba $1,061,615.43 de GMF sin cuenta en la disponibilidad de Jimmy. El análisis posterior confirmó que corresponde a 3 operaciones legítimas registradas **después** de generar el informe: IMH-118/01, MRI-2339/01 y MRI-2348/01. Las tres están correctamente incorporadas en SNP-008 (`ajustes_periodo = $1,061,615.43 ✓`).
- **Decisión del director:** No corregir. Los valores son correctos. El "exceso" era simplemente lag entre la generación del informe y el registro de los ajustes.
- **Estado:** Cerrado — documentado únicamente para referencia histórica. No se requiere ningún movimiento correctivo.

### Caso 7 — GMF JF: error neto en disponibilidad, corrección +$7,648.90

- **Situación:** Se identificaron dos errores en la disponibilidad de Juan Fernando, ambos relacionados con BE-7586:

  | # | Abono | Error | Detalle | Impacto en disponibilidad |
  |---|---|---|---|---|
  | 1 | BE-7586 abono 1 | Base incorrecta | GMF calculado sobre `fv_abono` ($9,798,871.72 × 0.004 = $39,195.49) en lugar de `abono_cash` ($9,631,467.55 × 0.004 = $38,525.87) | **−$669.62** (exceso registrado) |
  | 2 | BE-7586 abono 3 | GMF no registrado | `days_from_trade = 26 < 40` → correspondía registrar GMF; no fue registrado. Base correcta: `abono_cash × 0.004 = $8,318.52` | **−$8,318.52** (faltante) |

- **Error neto:** −$669.62 + $8,318.52 = **+$7,648.90** (disponibilidad de JF está subregistrada por $7,648.90)

- **Decisión del director:** Registrar dos movimientos trazables en `availability_adjustments`:
  - **Movimiento 1:** `amount = −$669.62` — corrección del exceso de GMF en abono 1 de BE-7586 (`concepto = 'GMF_CORRECCION'`, `afecta_utilidad = true`)
  - **Movimiento 2:** `amount = +$8,318.52` — registro del GMF faltante de abono 3 de BE-7586 (`concepto = 'GMF'`, `afecta_utilidad = true`)

- **Estado:** Pendiente de ejecución — corrección aprobada por director en 2026-04-28.

### Caso 8 — Delta V2: nuevos compradores con tasas distintas a 18%

- **Situación:** El universo V2 clean introduce 3 nuevos compradores con `buyer_rate_annual_pct` diferente de 18%: Edwin Novoa (16%, 16.5%), ALEX EDGARDO SANCHEZ BERMUDEZ (17%). Juan Fernando Rivas también tiene tranches al 20% (FE-644/01, op 35). Total: 6 tranches con tasa ≠ 18%.
- **Impacto:** Ninguno en la lógica del modelo. La fórmula `buyer_rate_dec = buyer_rate_annual_pct / 100` aplica igual para cualquier valor. En todos los casos `commission_pricing > 0` (deal_rate > buyer_rate).
- **Decisión:** Sin cambio de lógica. Solo actualizar el contrato para reflejar que el supuesto "todos los compradores = 18%" ya no aplica en V2.
- **Estado:** Documentado — no es error, es expansión del universo de compradores.

### Caso 9 — Delta V2: GMF de MRI-2348 (ops nuevas post-legacy)

- **Situación:** MRI-2348/01 (op=29, Jimmy) y MRI-2348/02 (op=29, JF) tienen full_payment con `days_from_trade = 9 < 40`. Son operaciones del delta V2 (no estaban en el universo legacy de 86 tranches).
  - MRI-2348/01: `payout = $121,121,928.09` → `GMF = $484,487.71` ✓ registrado en `ajustes.disponibilidad`
  - MRI-2348/02: `payout = $915,375.14` → `GMF = $3,661.50` ✓ registrado en `ajustes.disponibilidad`
- **Conclusión:** **Sin cambios frente a la regla GMF cerrada.** Las entradas están correctamente calculadas (`payout × 0.004`) y ya registradas. No se requiere ninguna corrección.

### Caso 10 — Delta V2: GMF de CAPITALES DE INVERSIONES — ✅ RESUELTO

- **Situación:** El archivo `ajustes.disponibilidad` contiene 4 entradas GMF para `buyer_tax_id=901298210` (CAPITALES DE INVERSIONES S.A.S). Inicialmente se interpretaron como GMF de pagos sin full_payment correspondiente.
- **Análisis definitivo:** Los 4 tranches son `origen_inversion = REINVERSION`. Los GMF registrados corresponden a **GMF_USO** (deducido de disponibilidad al momento de reinvertir), **no** a GMF_AJUSTE de pagos recibidos. La base usada es `pv_buyer_pricing × 0.004`, exactamente según la regla GMF_USO.

  | tranche | pv_buyer_pricing | GMF registrado | pv × 0.004 | match |
  |---|---|---|---|---|
  | BE-7674/01 | $20,363,703.34 | $81,454.8134 | $81,454.8134 | ✓ exacto |
  | BE-7676/01 | $4,220,353.85 | $16,881.4154 | $16,881.4154 | ✓ exacto |
  | BE-7677/01 | $3,588,327.70 | $14,353.3108 | $14,353.3108 | ✓ exacto |
  | BE-7690/01 | $11,827,615.12 | $47,310.4646 | $47,310.4605 | ✓ diff < $0.01 |

- **Conclusión:** Los 4 tranches CAPITALES están abiertos (sin full_payment ni partial_payment aún). Los GMF en ajustes son GMF_USO correctamente calculados al momento de la reinversión. **Sin corrección ni pendiente. Origen aclarado.**
- **Estado:** ✅ Cerrado — sin cambios frente a la regla GMF_USO ya establecida.

### Caso 11 — BE-7540/02: GMF lump sum — ✅ RESUELTO, con acción pendiente menor

- **Descomposición completa:** BE-7540/02 tiene 12 abonos, 10 con `days_from_trade < 40`. El lump sum de `$11,825.3240` registrado el 2026-03-29 equivale **exactamente** a la suma de `abono_cash × 0.004` de los **seqs 1-9** únicamente — verificado al centavo.

  | seq | pmt_date | days | abono_cash | GMF (abono×0.004) | en lump? |
  |---|---|---|---|---|---|
  | 1 | 2026-03-09 | 9 | $225,982.70 | $903.93 | ✓ |
  | 2 | 2026-03-09 | 9 | $192,493.37 | $769.97 | ✓ |
  | 3 | 2026-03-09 | 9 | $399,185.35 | $1,596.74 | ✓ |
  | 4 | 2026-03-13 | 13 | $744,079.26 | $2,976.32 | ✓ |
  | 5 | 2026-03-13 | 13 | $62,511.00 | $250.04 | ✓ |
  | 6 | 2026-03-13 | 13 | $270,206.00 | $1,080.82 | ✓ |
  | 7 | 2026-03-21 | 21 | $544,845.00 | $2,179.38 | ✓ |
  | 8 | 2026-03-23 | 23 | $322,266.00 | $1,289.06 | ✓ |
  | 9 | 2026-03-25 | 25 | $194,762.32 | $779.05 | ✓ |
  | 10 | 2026-03-30 | 30 | $19,898.39 | **$79.59** | ✗ ausente |
  | 11 | 2026-04-13 | 44 | $9,007.15 | $0 (≥40d) | n/a |
  | 12 | 2026-04-13 | 44 | $3,978,425.78 | $0 (≥40d) | n/a |
  | **Suma 1-9** | | | | **$11,825.3240** | = lump ✓ exacto |

- **Causa:** El lump sum fue registrado el 2026-03-29. El abono 10 ocurrió el día siguiente (2026-03-30). La base usada es correcta (`abono_cash × 0.004`, no `fv_abono`). No hay error de fórmula — solo falta el GMF del abono 10 porque no había ocurrido aún cuando se hizo el registro.
- **Implicación:** La disponibilidad de JF está **subregistrada en $79.59** por el GMF faltante del seq 10.
- **Decisión del director (2026-04-28):** Aceptar el lump sum histórico como válido (base correcta, seqs 1-9 OK). Registrar un ajuste complementario de `+$79.59` para el seq 10 faltante.
  - `concepto = 'GMF'`
  - `payment_date = 2026-03-30`
  - `tranche_doc_number = 'BE-7540/02'`
  - `amount = +$79.59`
  - `afecta_utilidad = true`
  - `buyer_tax_id = 16798861` (Juan Fernando Rivas)
- **Estado:** ✅ Análisis cerrado. Acción aprobada: registrar `+$79.59` antes del seeder. Ver Sección 13 — Checklist pre-seeder.

---

## 10. VALIDACIONES QUE DEBE PASAR CUALQUIER MIGRACIÓN FUTURA

Antes de confirmar cualquier INSERT masivo (seeder o migración), ejecutar estas validaciones:

### V1 — Verificación de pv_buyer_pricing
```
Para cada tranche migrado:
  calculado = fv_input / (1 + buyer_rate_dec)^(days_pricing / 365)
  diferencia = ABS(calculado - pv_buyer_pricing_excel)
  ASSERT diferencia < 1.0   ← tolerancia de $1 por tranche
```

### V2 — Verificación de commission_pricing
```
ASSERT commission_pricing = pv_buyer_pricing - pv_deal_pricing
ASSERT commission_pricing > 0   ← siempre positivo; deal_rate < buyer_rate
```

### V3 — Invariante de partial_payments
```
Para cada tranche con abonos:
  ASSERT ABS(Σ fv_abono - fv_portion) < 1.0        (si tranche cerrado)
  ASSERT ABS(Σ pv_abono - pv_buyer_pricing) < 1.0  (si tranche cerrado)
```

### V4 — Verificación de payout_to_buyer
```
Para cada full_payment:
  calculado = pv_settled * (1 + buyer_rate_dec)^(days_from_trade / 365)
  diferencia = ABS(calculado - payout_to_buyer_excel)
  ASSERT diferencia < 1.0
```

### V5 — Unicidad de full_payments
```
ASSERT no existen dos full_payments con el mismo tranche_doc_number
ASSERT no existen tranches que aparezcan en full_payments Y en partial_payments
```

### V6 — Integridad de fechas
```
ASSERT trade_date < max_payment_date
ASSERT payment_date >= trade_date   (para todos los pagos)
ASSERT cobertura = expected_payment_date + 7
ASSERT days_from_trade = payment_date - trade_date
```

### V7 — Conversión de tasa
```
Para cada operation:
  d = deal_discount_monthly_pct / 100
  ea_calculado = (1 - d)^(-12) - 1
  ASSERT ABS(ea_calculado - deal_rate_annual_ea) < 0.000001
```

### V8 — Encadenamiento de abonos
```
Para cada tranche con N abonos, ordenados por seq:
  abono_1.saldo_ini_fv = tranche.fv_input
  abono_1.saldo_ini_pv = tranche.pv_buyer_pricing
  Para i > 1:
    abono_i.saldo_ini_fv = abono_(i-1).saldo_fv
    abono_i.saldo_ini_pv = abono_(i-1).saldo_pv
```

### V9 — Separación de tasas (deal vs buyer)
```
Para cada tranche:
  ASSERT deal_rate_annual_ea != buyer_rate_dec              ← nunca iguales
  ASSERT commission_pricing > 0                            ← deal_rate > buyer_rate siempre
  ASSERT pv_deal_pricing < pv_buyer_pricing                ← consecuencia directa

Para cada cálculo de payout_to_buyer, pv_abono, fv_abono, valor_actual, remate:
  ASSERT tasa_usada = tranche.buyer_rate_dec               ← NUNCA deal_rate

Para pv_deal_pricing y commission_pricing:
  ASSERT tasa_usada = operation.deal_rate_annual_ea        ← NUNCA buyer_rate
```

### V10 — Conversión buyer_rate_dec
```
Para cada tranche:
  ASSERT ABS(buyer_rate_dec - buyer_rate_annual_pct / 100) < 1e-10
  ← NO se aplica (1-d)^(-12)-1 a buyer_rate_annual_pct
```

---

## 11. QUÉ COSAS NO DEBE INFERIR NINGÚN AGENTE

Las siguientes decisiones requieren confirmación humana explícita antes de implementarse. **Ningún agente debe asumirlas, completarlas, ni aproximarlas.**

1. **El valor de `saldo_cobertura` para overrides históricos.** Si el Excel tiene un valor diferente al de la fórmula, no inferir cuál es correcto — escalar.

2. **La `deal_discount_monthly_pct` de una operación.** No reconstruirla desde `deal_rate_annual_ea`. Es dato de entrada, no calculable en reversa de forma unívoca.

3. **El tipo de corredor (INTERNO / EXTERNO) de una operación.** Determina el split 60/40 vs 50/50. No inferirlo del contexto, de nombres, ni de patrones previos. Debe estar explícito en `asignacion_corredores`.

4. **Si un tranche es REINVERSION o NUEVO** cuando no hay registro en `uso_disponibilidad`. No asumir NUEVO por defecto en un seeder masivo sin verificar primero.

5. **La fecha de pago de un abono parcial.** No redondear, no aproximar, no usar la fecha del día. Un día de diferencia cambia `pv_abono` y rompe la cadena.

6. **Si un abono de cierre es modo remate o modo estándar.** El flag `es_remate` debe venir del contexto del usuario. No inferirlo del monto del abono, salvo que `ABS(saldo_pv) < 500` (tolerancia definida). Ver `FORMULAS_PARTIAL_PAYMENTS_SUPABASE.md` sección MODO REMATE.

7. **El split de comisión cuando no hay corredores registrados.** Si `asignacion_corredores` está vacía para una operación, aplicar 60/40 (INTERNO por defecto) — pero documentarlo explícitamente en el INSERT, no dejarlo implícito.

8. **El `buyer_rate_annual_pct` de un comprador.** Puede variar por operación. No tomar la tasa de una operación anterior y reutilizarla en una nueva sin verificar.

9. **Qué tranche corresponde a qué snapshot de disponibilidad** en casos de REINVERSION con múltiples snapshots activos. Requiere revisión manual del estado de disponibilidad en la fecha de la operación.

10. **Cualquier campo con valor en blanco o NULL en el Excel fuente.** No rellenar con ceros, promedios, ni valores por defecto sin autorización humana explícita.

---

## 12. MAPA DE USO DE TASAS

Referencia definitiva: qué tasa usa cada cálculo. Evidencia directa de fórmulas del Excel verificadas.

| Cálculo | Tasa | Fórmula Excel fuente | Interés |
|---|---|---|---|
| `deal_rate_annual_ea` | `deal_discount_monthly_pct` | `=(1-E/100)^(-12)-1` — OPERATIONS col F | anticipada→EA |
| `buyer_rate_dec` | `buyer_rate_annual_pct` | `/100` — macro al INSERT | EA directa |
| `pv_buyer_pricing` | `buyer_rate_dec` | `fv_input / (1+r)^(days_pricing/365)` — macro | compuesto |
| `pv_deal_pricing` | `deal_rate_annual_ea` | `fv_input / (1+deal_r)^(days_pricing/365)` — macro | compuesto |
| `commission_pricing` | ambas (diferencia) | `pv_buyer_pricing - pv_deal_pricing` | — |
| `payout_to_buyer` | `buyer_rate_dec` | `FV(r, days_from_trade/365, 0, -pv_settled)` | compuesto ✓ |
| `saldo_cobertura` | `buyer_rate_dec` | `FV(r, dias_cob/365, 0, -payout) - payout` | compuesto ✓ |
| `pv_abono` | `buyer_rate_dec` | `PV(r, days_from_trade/365, 0, -abono)` | compuesto ✓ |
| `fv_abono` | `buyer_rate_dec` | `FV(r, days_pricing/365, 0, -pv_abono)` | compuesto ✓ |
| `saldo_fv` / `saldo_pv` | — (aritmética) | `saldo_ini - abono` | — |
| `vr_actual_saldo` (VIEW) | `buyer_rate_dec` | `FV(r, (HOY-pmt_date)/365, 0, -saldo_fv)` | compuesto ✓ |
| `valor_actual` sin pago (VIEW) | `buyer_rate_dec` | **Supabase:** `pv*(1+r)^(t/365)` ← compuesto canónico | compuesto ✓ |
| `valor_actual` sin pago (Excel legacy) | `buyer_rate_dec` | `pv*(1+r*t/365)` ← simple, solo auditoría | simple ⚠ |
| utilidad del comprador (full) | `buyer_rate_dec` (indirecto) | `payout_to_buyer - pv_settled` | — |
| utilidad del comprador (partial) | `buyer_rate_dec` (indirecto) | `abono - pv_abono` | — |
| `monto_usado_pv` (disponibilidad) | `buyer_rate_dec` (indirecto) | = `pv_buyer_pricing` del tranche destino | — |
| saldo disponible | — (aritmética) | `total_disponible - SUM(monto_usado_pv + gmf)` | — |
| remate (modo remate) | `buyer_rate_dec` | misma fórmula pv_abono con `pv_abono = saldo_ini_pv` | compuesto ✓ |

**Columna fuente en TRANCHES para buyer_rate_dec:** col O — hardcodeado por macro al INSERT (`buyer_rate_annual_pct / 100`).
**Columna fuente en TRANCHES para deal_rate_annual_dec:** col P — lookup a OPERATIONS col F.

---

## 13. CHECKLIST PRE-SEEDER — AJUSTES GMF OBLIGATORIOS

Antes de ejecutar cualquier seeder o migración masiva, registrar estos 3 ajustes en `availability_adjustments`. Son pre-condición del seeder, no post-condición.

### Estado de ajustes GMF (aprobados por director 2026-04-28)

| # | tranche | seq | concepto | amount | payment_date | buyer_tax_id | afecta_utilidad | estado |
|---|---|---|---|---|---|---|---|---|
| 1 | BE-7586 | abono 1 | `GMF_CORRECCION` | **−$669.62** | 2026-03-13 | 16798861 (JF) | true | ⏳ pendiente |
| 2 | BE-7586 | abono 3 | `GMF` | **+$8,318.52** | 2026-03-30 | 16798861 (JF) | true | ⏳ pendiente |
| 3 | BE-7540/02 | seq 10 | `GMF` | **+$79.59** | 2026-03-30 | 16798861 (JF) | true | ⏳ pendiente |
| | | | **Neto total JF** | **+$7,728.49** | | | | |

### Contexto de cada ajuste

**Ajuste 1 — BE-7586 abono 1, −$669.62 (Caso 7):**
GMF registrado con base incorrecta (`fv_abono × 0.004 = $39,195.49`). Debe ser `abono_cash × 0.004 = $38,525.87`. Corrección: `$38,525.87 − $39,195.49 = −$669.62`.

**Ajuste 2 — BE-7586 abono 3, +$8,318.52 (Caso 7):**
GMF de abono 3 nunca registrado. `days_from_trade = 26 < 40`. Base: `$2,079,630.77 × 0.004 = $8,318.52`.

**Ajuste 3 — BE-7540/02 seq 10, +$79.59 (Caso 11):**
Lump sum de seqs 1–9 ($11,825.32) registrado el 2026-03-29. Abono 10 ocurrió el día siguiente (2026-03-30). Base: `$19,898.39 × 0.004 = $79.59`. El lump sum histórico es válido — solo falta este evento.

### Validaciones adicionales pre-seeder (GMF)

```
ASSERT ajuste_1 registrado con amount = -669.62 y concepto = 'GMF_CORRECCION'
ASSERT ajuste_2 registrado con amount = +8318.52 y concepto = 'GMF'
ASSERT ajuste_3 registrado con amount = +79.59 y concepto = 'GMF'

-- Verificar neto por comprador antes y después:
SELECT buyer_tax_id, SUM(amount) AS neto_ajustes
FROM availability_adjustments
WHERE concepto IN ('GMF', 'GMF_CORRECCION')
  AND buyer_tax_id = 16798861
GROUP BY buyer_tax_id;
-- Resultado esperado post-ajustes: neto incrementa en +7,728.49 vs estado previo

-- Confirmar CAPITALES: GMF_USO ya correctos, sin ajuste requerido
SELECT tranche_doc_number, amount
FROM availability_adjustments
WHERE buyer_tax_id = 901298210 AND concepto = 'GMF';
-- Debe mostrar: BE-7674/01=81454.81, BE-7676/01=16881.42, BE-7677/01=14353.31, BE-7690/01=47310.46
-- Todos son GMF_USO (reinversión). No requieren corrección.
```

### Entidades sin acción requerida

| Comprador | Entidad | Motivo |
|---|---|---|
| Jimmy Ramon Naranjo | Todos | Sin errores detectados en GMF. MRI-2348 correctamente registrado. |
| CAPITALES DE INVERSIONES | BE-7674/01, BE-7676/01, BE-7677/01, BE-7690/01 | GMF_USO correctos (pv_buyer × 0.004). Tranches abiertos. |
| R&G CAPITAL SAS | — | Sin GMF pendiente identificado. |
| Edwin Novoa | — | Sin pagos en V2 aún. |
| ALEX EDGARDO SANCHEZ BERMUDEZ | — | Sin pagos en V2 aún. |
| Martha Lucia Ramirez de Rivas | — | Sin pagos en V2 aún. |

---

*Este documento es fuente de autoridad. Última actualización: 2026-04-28.*
*Cambios requieren verificación numérica contra el Excel fuente y commit en `docs/` con evidencia.*
*v1.1 — 2026-04-28: Sección 2.6 GMF ajustes de disponibilidad; regla `abono_cash × 0.004` en partial payments; fórmula prohibida `fv_abono × 0.004`; Casos 6 y 7 en excepciones históricas.*
*v1.2 — 2026-04-28: Sección 2.1 ampliada con evidencia de 86 tranches y 20 ops; Sección 2.3 `valor_actual` compuesto canónico (decisión directiva) + legacy simple documentado; Sección 5 ampliada con tasas como campos inmutables; Sección 7 reescrita con separación deal vs buyer y guardrails; Sección 8 + 4 fórmulas prohibidas nuevas (tasa anticipada incorrecta, cruce de tasas, interés simple en valor_actual); Sección 10 + V9/V10; Sección 12 nueva: Mapa de uso de tasas.*
*v1.3 — 2026-04-28: Universo oficial actualizado a V2 clean (45 ops / 98 docs / 175 tranches / 21 fp / 21 pp) con referencia a validación Codex 037; tabla de buyer_rates actualizada con 5 valores (16%, 16.5%, 17%, 18%, 20%); referencias a 86/20 tranches/ops corregidas a 175/45; Casos 8-11 añadidos y cerrados: nuevos compradores delta V2 (8), GMF MRI-2348 confirmado (9), CAPITALES GMF_USO resuelto (10), BE-7540/02 lump sum resuelto con +$79.59 pendiente de registro (11).*
