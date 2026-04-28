# EXCEL TO SUPABASE — FINANCIAL CONTRACT
**Sistema:** SuCapital / Struktura — Factoring (Compra de cartera al descuento)
**Fuente:** Registro_Operaciones_Template_PowerQuery.xlsx (verificado al centavo)
**Propósito:** Contrato técnico inamovible para migraciones, agentes y desarrolladores.
**Fecha:** 2026-04-28
**Versión:** 1.0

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

### 2.1 Conversión de tasa (TRANCHES)

```
d  = deal_discount_monthly_pct / 100   ← tasa de descuento mensual ANTICIPADA

deal_rate_annual_ea = (1 - d)^(-12) - 1
buyer_rate_dec      = buyer_rate_annual_pct / 100   ← ya viene como EA directamente
```

### 2.2 Campos de pricing (TRANCHES)

```
days_pricing     = max_payment_date - trade_date

fv_portion       = fv_input   (siempre FV en el sistema actual)

pv_buyer_pricing = fv_portion / (1 + buyer_rate_dec)^(days_pricing / 365)

pv_deal_pricing  = fv_portion / (1 + deal_rate_annual_ea)^(days_pricing / 365)

commission_pricing = pv_buyer_pricing - pv_deal_pricing
```

### 2.3 Valor Actual dinámico en VIEW (TRANCHES cols X, Y, Z, AA)

```
-- Caso 1: tranche tiene full_payment
valor_actual   = 0
saldo_pv_actual = 0
saldo_fv_actual = 0
estado_tranche  = 'CERRADO'

-- Caso 2: tranche tiene partial_payments
valor_actual    = saldo_fv_ultimo * (1 + buyer_rate_dec)^((HOY - fecha_ultimo_abono) / 365)
saldo_pv_actual = saldo_pv del último abono
saldo_fv_actual = saldo_fv_factura del último abono
estado_tranche  = 'CERRADO' si ABS(saldo_pv_actual) < 500, si no 'ACTIVO'

-- Caso 3: sin ningún pago
valor_actual    = pv_buyer_pricing * (1 + buyer_rate_dec)^((HOY - trade_date) / 365)
saldo_pv_actual = pv_buyer_pricing
saldo_fv_actual = fv_input
estado_tranche  = 'ACTIVO'
```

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

Una vez insertados, estos campos son **inmutables**. Representan el acuerdo de pricing al momento de la operación. Recalcularlos después sería un error de negocio.

| Campo | Por qué no recalcular |
|---|---|
| `pv_buyer_pricing` | Es el precio pactado con el comprador en el momento de la operación. Cambia si cambia `buyer_rate_annual_pct` o `max_payment_date`, pero eso no ocurre después del INSERT. |
| `pv_deal_pricing` | Precio del deal al momento de la operación. Inalterable post-INSERT. |
| `commission_pricing` | Comisión pactada. Se gira el día de la operación. No se recalcula aunque la factura se pague tarde. |
| `pv_settled` en full_payments | Siempre es `pv_buyer_pricing` del tranche. No cambia. |
| `fv_abono` en partial_payments | Es el equivalente FV del abono. Una vez insertado, define el saldo encadenado. Modificarlo rompe la cadena. |
| `saldo_ini_fv` / `saldo_ini_pv` | Son el punto de partida del encadenamiento. Recalcularlos invalida todos los abonos posteriores. |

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

## 7. REGLA DE TASA ANTICIPADA

La `deal_discount_monthly_pct` es una **tasa de descuento anticipada** (se cobra sobre el FV al inicio del período, no sobre el capital al final).

### Conversión correcta a tasa efectiva anual:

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

Ambas formas producen el mismo resultado. La forma canónica es `(1 - d)^(-12) - 1`.

**Nota:** `buyer_rate_annual_pct` ya viene expresado directamente como tasa EA (no como tasa de descuento). Solo se divide por 100. No necesita la conversión anterior.

---

## 8. FÓRMULAS PROHIBIDAS

Las siguientes fórmulas están explícitamente prohibidas. Su uso produce valores incorrectos que pasan desapercibidos porque parecen razonables.

| Fórmula prohibida | Por qué está prohibida | Fórmula correcta |
|---|---|---|
| `(1 + d)^12 - 1` | Trata la tasa anticipada como vencida. Subestima el EA. | `(1 - d)^(-12) - 1` |
| `PV * (1 + r * t/365)` | Interés simple — el sistema usa siempre compuesto. | `PV * (1 + r)^(t/365)` |
| `FV * r * t/365` | Interés simple sobre FV. | `FV / (1 + r)^(t/365)` para obtener PV |
| `pv_buyer_pricing` como monto de retorno al comprador | El retorno real incluye los días transcurridos. PV y payout_to_buyer son distintos. | `pv_settled * (1 + r)^(days_from_trade/365)` |
| `fv_input * r * t / 365` | Interés simple para calcular rendimiento. | `pv_buyer_pricing * (1+r)^(t/365) - pv_buyer_pricing` |
| Denominar en base 360 | El sistema usa 365 días. | Siempre `t / 365` |
| Recalcular `pv_buyer_pricing` al momento de un pago | Es el precio pactado, no el valor actual. Son cosas distintas. | Usar el valor almacenado en la tabla. |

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
- **Estado:** Identificar cuántos de los 38 tranches son REINVERSION en Fase 0 antes de cualquier seeder.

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

*Este documento es fuente de autoridad. Última actualización: 2026-04-28.*
*Cambios requieren verificación numérica contra el Excel fuente y commit en `docs/` con evidencia.*
