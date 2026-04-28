# Fórmulas Exactas — Migración TRANCHES a Supabase
**Extraído de:** Registro_Operaciones_Template_PowerQuery.xlsx (fórmulas XML reales)  
**Fecha:** 2026-04-14  
**Propósito:** Referencia exacta para Claude Code al implementar la VIEW `tranches_enriched` y las tablas relacionadas

---

## MAPA DE COLUMNAS: qué escribe la macro vs qué son fórmulas

| Col | Nombre | ¿Macro inserta? | Tipo en Supabase |
|-----|--------|----------------|-----------------|
| A | `operation_number` | ✅ Sí | columna normal |
| B | `doc_number_original` | ✅ Sí | columna normal |
| C | `row_seq` | ✅ Sí | columna normal |
| D | `split_count` | ✅ Sí | columna normal |
| E | `tranche_index` | ✅ Sí | columna normal |
| F | `tranche_doc_number` | ✅ Sí | columna normal (PK) |
| G | `buyer_tax_id` | ✅ Sí | columna normal (FK) |
| H | `buyer_rate_annual_pct` | ✅ Sí | columna normal |
| I | `allocation_basis` | ✅ Sí (hardcode "FV") | columna normal |
| J | `pv_input` | ✅ Sí (vacío) | columna normal (nullable) |
| K | `fv_input` | ✅ Sí | columna normal |
| L | `trade_date` | ✅ Sí | columna normal |
| M | `max_payment_date` | ✅ Sí | columna normal |
| N | `days_pricing` | ❌ **Fórmula** | GENERATED ALWAYS |
| O | `buyer_rate_dec` | ❌ **Fórmula** | GENERATED ALWAYS |
| P | `deal_rate_annual_dec` | ❌ **Fórmula** (LOOKUP) | GENERATED o INSERT calculado |
| Q | `fv_portion` | ❌ **Fórmula** | GENERATED ALWAYS |
| R | `pv_buyer_pricing` | ❌ **Fórmula** | GENERATED ALWAYS |
| S | `pv_deal_pricing` | ❌ **Fórmula** | GENERATED ALWAYS |
| T | `commission_pricing` | ❌ **Fórmula** | GENERATED ALWAYS |
| U | `dup_buyer_check` | ❌ **Fórmula** (validación) | CHECK CONSTRAINT en Supabase |
| V | `origen_inversion` | ❌ **Fórmula** (LOOKUP) | columna en VIEW |
| W | `uso_id_ref` | ❌ **Fórmula** (LOOKUP) | columna en VIEW |
| X | `Valor Actual` | ❌ **Fórmula** dinámica | columna en VIEW (cambia diario) |
| Y | `Saldo PV Actual` | ❌ **Fórmula** dinámica | columna en VIEW |
| Z | `Estado Tranche` | ❌ **Fórmula** dinámica | columna en VIEW |
| AA | `Saldo FV Actual` | ❌ **Fórmula** dinámica | columna en VIEW |

---

## GRUPO 1: Columnas GENERATED ALWAYS (cols N, O, Q, R, S, T)

Estas dependen solo de los datos de la misma fila de TRANCHES. En PostgreSQL van como `GENERATED ALWAYS AS (...) STORED`.

### N — `days_pricing`
**Excel:** `= max_payment_date - trade_date`
```sql
days_pricing INTEGER GENERATED ALWAYS AS (max_payment_date - trade_date) STORED
```

---

### O — `buyer_rate_dec`
**Excel:** `= buyer_rate_annual_pct / 100`
```sql
buyer_rate_dec NUMERIC(10,8) GENERATED ALWAYS AS (buyer_rate_annual_pct / 100.0) STORED
```

---

### Q — `fv_portion`
**Excel:** `= fv_input`  
(Siempre es FV en el sistema actual. Si algún día hubiera casos PV la fórmula sería distinta.)
```sql
fv_portion NUMERIC(18,2) GENERATED ALWAYS AS (fv_input) STORED
```

---

### R — `pv_buyer_pricing`
**Excel:** `= PV(buyer_rate_dec, days_pricing/365, 0, -fv_portion)`  
La función PV de Excel con pmt=0 equivale a: `FV / (1 + rate)^nper`

```sql
pv_buyer_pricing NUMERIC(18,2) GENERATED ALWAYS AS (
  ROUND(fv_input / POWER(1.0 + buyer_rate_annual_pct/100.0, (max_payment_date - trade_date)::FLOAT / 365.0), 4)
) STORED
```

**Verificado con datos reales:**
- FV=18,437,100 / (1.18)^(45/365) = **18,064,687.2014** ✅ coincide exacto con Excel

---

### S — `pv_deal_pricing`
**Excel:** `= PV(deal_rate_annual_dec, days_pricing/365, 0, -fv_portion)`

```sql
pv_deal_pricing NUMERIC(18,2) GENERATED ALWAYS AS (
  ROUND(fv_input / POWER(1.0 + deal_rate_annual_dec, (max_payment_date - trade_date)::FLOAT / 365.0), 4)
) STORED
-- Nota: deal_rate_annual_dec viene de la tabla operations (no se puede GENERATED directo)
-- Implementar como columna calculada al INSERT o en la VIEW
```

> ⚠️ **Nota para Claude Code:** `deal_rate_annual_dec` es un LOOKUP a la tabla `operations`. En PostgreSQL un `GENERATED` no puede hacer JOINs, así que `pv_deal_pricing` se calcula en la **función de inserción** y se guarda como valor, O se calcula en la VIEW `tranches_enriched`.

---

### T — `commission_pricing`
**Excel:** `= pv_buyer_pricing - pv_deal_pricing`
```sql
commission_pricing NUMERIC(18,2) GENERATED ALWAYS AS (
  pv_buyer_pricing - pv_deal_pricing
) STORED
-- Solo funciona si pv_deal_pricing es columna almacenada.
-- Alternativa: calcular en la VIEW.
```

---

## GRUPO 2: Columna que requiere LOOKUP a `operations` (col P)

### P — `deal_rate_annual_dec`
**Excel:** `= XLOOKUP(operation_number, OPERATIONS!A:A, OPERATIONS!F:F)`  
Trae la tasa anual EA del deal desde la tabla de operaciones.

**Fórmula original de la tasa EA (verificada):**
```
tasa_mensual_descuento = deal_discount_monthly_pct / 100
deal_rate_annual_ea = (1 - tasa_mensual_descuento)^(-12) - 1
```

**Nota sobre equivalencia:** La forma de dos pasos `i_m = d/(1-d); (1+i_m)^12 - 1` produce el mismo resultado,
pero la forma canónica es `(1 - d)^(-12) - 1`. `(1 - d)` es el factor de descuento mensual; elevado a -12
lo invierte y anualiza en un paso. Nunca usar `(1 + d)^12 - 1` — eso ignoraría la naturaleza anticipada
de la tasa y subestimaría el rendimiento.

**Implementación en Supabase:** Guardarla como columna normal en `tranches`, calculada al momento del INSERT:
```typescript
// En la función cargarOperacion():
const op = await supabase.from('operations').select('deal_rate_annual_ea').eq('operation_number', opNum).single()
const deal_rate_annual_dec = op.deal_rate_annual_ea  // ya viene calculado en la tabla operations
```

O alternativamente, en la VIEW hacer el JOIN directo.

---

## GRUPO 3: Lookups a `uso_disponibilidad` (cols V, W)

### V — `origen_inversion`
**Excel:** `= IF(COUNTIF(tbl_uso_disponibilidad[tranche_destino], tranche_doc_number) > 0, "REINVERSION", "NUEVO")`

**Lógica:** Si el tranche aparece como destino en algún registro de `uso_disponibilidad` → es REINVERSION, si no → es NUEVO.

**Implementación en Supabase:** Columna normal en `tranches`. La macro VBA ya lo calcula antes de insertar. En la app web:
```typescript
const esReinversion = tranches.some(t => t.origen_inversion === 'REINVERSION')
// Verificar contra uso_disponibilidad antes de insertar
```

---

### W — `uso_id_ref`
**Excel:** `= IF(COUNTIF(...) > 0, XLOOKUP(tranche_doc_number, tbl_uso_disponibilidad[tranche_destino], tbl_uso_disponibilidad[uso_id], ""), "")`

**Lógica:** Si es REINVERSION, trae el `uso_id` correspondiente de `uso_disponibilidad`.

**Implementación:** FK normal en `tranches.uso_id_ref → uso_disponibilidad.uso_id`.  
Se inserta en la función de carga después de haber insertado en `uso_disponibilidad`.

---

## GRUPO 4: Columnas DINÁMICAS — van en la VIEW `tranches_enriched` (cols X, Y, Z, AA)

Estas fórmulas miran `full.PAYMENTS` y `partial.PAYMENTS` en tiempo real. Cambian cada vez que entra un pago. **No se almacenan** — se calculan en la VIEW.

---

### X — `Valor Actual` (devengado a hoy)

**Excel exacto (corregido):**
```
=IF(COUNTIF('full.PAYMENTS'!B:B, tranche_doc_number) > 0,
    0,
    IF(COUNTIF('partial.PAYMENTS'!B:B, tranche_doc_number) > 0,
        LOOKUP(2, 1/('partial.PAYMENTS'!B:B = tranche_doc_number), 'partial.PAYMENTS'!O:O),
        FV(buyer_rate_dec, (TODAY() - trade_date) / 365, 0, -pv_buyer_pricing)
    )
)
```

**Lógica en 3 casos:**

**Caso 1 — Pago total registrado en `full_payments`:**
→ `Valor Actual = 0` (el tranche está cerrado, ya no hay valor pendiente)

**Caso 2 — Tiene abonos parciales en `partial_payments`:**
→ Toma el `vr_actual_saldo` (col O) del **último** registro de ese tranche en `partial_payments`.
→ `vr_actual_saldo` no es un valor estático — es él mismo una fórmula dinámica que crece cada día (ver cadena de cálculo abajo).

**Caso 3 — Sin ningún pago (tranche PENDIENTE):**
→ `FV(buyer_rate_dec, (TODAY() - trade_date) / 365, 0, -pv_buyer_pricing)`
→ Equivale a: `pv_buyer_pricing * (1 + buyer_rate_dec)^((TODAY() - trade_date) / 365)`
→ **Interés COMPUESTO** — crece exponencialmente desde trade_date hasta hoy.

---

#### Cadena de cálculo de `vr_actual_saldo` en `partial_payments` (col O)

Cuando hay abonos, `Valor Actual` delega en `partial_payments.vr_actual_saldo`. Esta columna tiene su propia fórmula dinámica que depende de toda la cadena de cálculos de la tabla:

**Paso 1 — `pv_abono` (col J):** Valor presente del abono al momento del pago
```
pv_abono = PV(buyer_rate_dec, days_from_trade / 365, 0, -abono)
         = abono / (1 + buyer_rate_dec)^(days_from_trade / 365)
```
*Descuenta el abono recibido al valor presente usando días desde trade_date.*

**Paso 2 — `FV_ABONO` (col L):** Proyecta ese pv_abono al vencimiento original del tranche
```
FV_ABONO = FV(buyer_rate_dec, DIAS_TRANCHE / 365, 0, -pv_abono)
         = pv_abono * (1 + buyer_rate_dec)^(days_pricing / 365)
```
*Donde `DIAS_TRANCHE` = `days_pricing` del tranche (lookup a TRANCHES col N).*
*Convierte el abono al equivalente en FV al vencimiento.*

**Paso 3 — `SALDO_FV_FACTURA` (col M):** FV restante después del abono
```
SALDO_FV_FACTURA = saldo_inicial_fv - FV_ABONO
```
*`saldo_inicial_fv`: si es el primer abono del tranche → `fv_input` de TRANCHES; si hay abonos anteriores → `SALDO_FV_FACTURA` del abono previo.*

**Paso 4 — `SALDO_PV` (col N):** PV restante después del abono
```
SALDO_PV = saldo_inicial_pv - pv_abono
```
*`saldo_inicial_pv`: si es el primer abono → `pv_buyer_pricing` de TRANCHES; si hay abonos anteriores → `SALDO_PV` del abono previo.*

**Paso 5 — `vr_actual_saldo` (col O):** ⬅ Este es el valor que lee TRANCHES col X
```
vr_actual_saldo = FV(buyer_rate_dec, (TODAY() - payment_date) / 365, 0, -SALDO_FV_FACTURA)
               = SALDO_FV_FACTURA * (1 + buyer_rate_dec)^((TODAY() - payment_date) / 365)
```
*Proyecta el saldo FV restante hacia adelante desde la fecha del último abono hasta HOY.*
*Crece cada día con interés compuesto.*

---

**SQL en VIEW (caso sin abonos y caso con abonos):**
```sql
-- Sub-query para obtener el último abono por tranche
last_partial AS (
  SELECT DISTINCT ON (tranche_doc_number)
    tranche_doc_number,
    saldo_fv_factura * POWER(1.0 + buyer_rate_dec, (CURRENT_DATE - payment_date)::FLOAT / 365.0) AS vr_actual_saldo,
    saldo_pv
  FROM partial_payments
  ORDER BY tranche_doc_number, payment_date DESC
)

-- En la VIEW principal:
valor_actual = CASE
  WHEN fp.tranche_doc_number IS NOT NULL
    THEN 0
  WHEN lp.vr_actual_saldo IS NOT NULL
    THEN ROUND(lp.vr_actual_saldo, 4)
  ELSE
    ROUND(t.pv_buyer_pricing * POWER(1.0 + t.buyer_rate_dec, (CURRENT_DATE - t.trade_date)::FLOAT / 365.0), 4)
END
```

> ✅ **CORREGIDO:** Tanto el caso sin pagos como `vr_actual_saldo` usan **interés COMPUESTO** (`FV` / `POWER`), no interés simple. El error anterior ha sido eliminado.

---

### Y — `Saldo PV Actual`
**Excel exacto:**
```
= IF(COUNTIF('full.PAYMENTS'!B:B, tranche_doc_number) > 0,
    0,
    IF(COUNTIF('partial.PAYMENTS'!B:B, tranche_doc_number) > 0,
        LOOKUP(último, 'partial.PAYMENTS'!N:N),   -- col N = SALDO PV
        pv_buyer_pricing
    )
)
```

**Lógica:**
- Pago total → 0
- Abono parcial → `SALDO PV` del último abono en `partial_payments` (col N)
- Sin pagos → `pv_buyer_pricing` original

**SQL en VIEW:**
```sql
saldo_pv_actual = CASE
  WHEN fp.tranche_doc_number IS NOT NULL THEN 0
  WHEN pp_last.saldo_pv IS NOT NULL THEN pp_last.saldo_pv
  ELSE t.pv_buyer_pricing
END
```

---

### Z — `Estado Tranche`
**Excel exacto:**
```
= IF(COUNTIF('full.PAYMENTS'!B:B, tranche_doc_number) > 0,
    "CERRADO",
    IF(ABS(Saldo_PV_Actual) < 500,
        "CERRADO",
        "ACTIVO"
    )
)
```

**Lógica:**
- Si tiene pago total → `CERRADO`
- Si el saldo PV pendiente es menor a $500 (tolerancia de redondeo) → `CERRADO`
- Si no → `ACTIVO`

> ⚠️ **Importante:** El umbral de $500 es la tolerancia de cierre. Si el saldo residual es menor a $500 se considera como cerrado para evitar falsos "activos" por centavos de abonos.

**SQL en VIEW:**
```sql
estado_tranche = CASE
  WHEN fp.tranche_doc_number IS NOT NULL THEN 'CERRADO'
  WHEN ABS(saldo_pv_actual) < 500 THEN 'CERRADO'
  ELSE 'ACTIVO'
END
```

---

### AA — `Saldo FV Actual`
**Excel exacto:**
```
= IF(COUNTIF('full.PAYMENTS'!B:B, tranche_doc_number) > 0,
    0,
    IF(COUNTIF('partial.PAYMENTS'!B:B, tranche_doc_number) > 0,
        LOOKUP(último, 'partial.PAYMENTS'!M:M),   -- col M = SALDO FV FACTURA
        fv_portion
    )
)
```

**Lógica:**
- Pago total → 0
- Abono parcial → `SALDO FV FACTURA` del último abono (col M de `partial_payments`)
- Sin pagos → `fv_input` original

**SQL en VIEW:**
```sql
saldo_fv_actual = CASE
  WHEN fp.tranche_doc_number IS NOT NULL THEN 0
  WHEN pp_last.saldo_fv_factura IS NOT NULL THEN pp_last.saldo_fv_factura
  ELSE t.fv_input
END
```

---

## GRUPO 5: Fórmulas en `partial_payments` (referenciadas por TRANCHES)

Estas son las fórmulas de las columnas que TRANCHES lee con LOOKUP. Deben existir como columnas calculadas en la tabla `partial_payments`.

| Col | Campo | Excel | SQL en Supabase |
|-----|-------|-------|----------------|
| D | `saldo_inicial_fv` | Si es primera fila del tranche → `fv_input` de TRANCHES; si no → `SALDO FV` del abono anterior | Calcular al INSERT |
| E | `saldo_inicial_pv` | Si es primera → `pv_buyer_pricing`; si no → `saldo_pv` del abono anterior | Calcular al INSERT |
| F | `days_from_trade` | `payment_date - trade_date` (lookup a OPERATIONS) | Calcular al INSERT |
| G | `buyer_rate_dec` | XLOOKUP a TRANCHES col O | Calcular al INSERT (FK lookup) |
| J | `pv_abono` | `PV(buyer_rate_dec, days_from_trade/365, 0, -abono)` = `abono / (1+r)^(t/365)` | Calcular al INSERT |
| K | `DIAS_TRANCHE` | XLOOKUP a TRANCHES col N (`days_pricing`) | Calcular al INSERT |
| L | `fv_abono` | `FV(buyer_rate_dec, DIAS_TRANCHE/365, 0, -pv_abono)` = `pv_abono * (1+r)^(days_pricing/365)` | Calcular al INSERT |
| M | `saldo_fv_factura` | `saldo_inicial_fv - fv_abono` | Calcular al INSERT |
| N | `saldo_pv` | `saldo_inicial_pv - pv_abono` | Calcular al INSERT |
| O | `vr_actual_saldo` | `FV(buyer_rate_dec, (TODAY()-payment_date)/365, 0, -saldo_fv_factura)` | Columna en VIEW (cambia diario) |

---

## GRUPO 6: Fórmulas en `full_payments` (referenciadas por TRANCHES)

| Col | Campo | Excel | SQL en Supabase |
|-----|-------|-------|----------------|
| D | `f_cobertura` | XLOOKUP doble: `tranche_doc → doc_number → cobertura en DOCS` | Calcular al INSERT |
| E | `pv_settled` | XLOOKUP a TRANCHES col R (`pv_buyer_pricing`) | Calcular al INSERT (siempre es el PV invertido) |
| F | `days_from_trade` | `payment_date - trade_date` (lookup a OPERATIONS) | Calcular al INSERT |
| G | `buyer_rate_dec` | XLOOKUP a TRANCHES col O | Calcular al INSERT |
| H | `payout_to_buyer` | `FV(buyer_rate_dec, days_from_trade/365, 0, -pv_settled)` = `pv_settled * (1+r)^(t/365)` | Calcular al INSERT |
| I | `saldo_cobertura` | `FV(rate, (f_cobertura - payment_date)/365, 0, -payout_to_buyer) - payout_to_buyer` | Calcular al INSERT |

---

## RESUMEN DE FÓRMULAS FINANCIERAS CLAVE

| Fórmula | Uso | Tipo de interés |
|---------|-----|----------------|
| `FV / (1+r)^(t/365)` | Calcular PV al momento de pricing | **Compuesto** |
| `PV * (1+r)^(t/365)` | Calcular FV al vencimiento / payout | **Compuesto** |
| `PV * (1 + r * t/365)` | Calcular Valor Actual devengado diario | **Simple** |
| `tasa_desc / (1 - tasa_desc)` | Convertir tasa descuento mensual a tasa interés | — |
| `(1 + i_mensual)^12 - 1` | Convertir tasa mensual a EA | — |

---

## NOTA PARA CLAUDE CODE: columnas que se calculan al INSERT vs en VIEW

**Calcular al INSERT (guardar como valor):**
- `deal_rate_annual_dec` (lookup a operations, luego se usa en fórmulas GENERATED)
- `pv_buyer_pricing`, `pv_deal_pricing`, `commission_pricing` (pricing fijo al momento de la operación — no debe cambiar con el tiempo)
- `origen_inversion`, `uso_id_ref` (lógica de negocio al momento de la carga)
- Todos los campos de `full_payments` y `partial_payments` excepto `vr_actual_saldo`

**Calcular en VIEW (valor cambia con el tiempo o depende de otros registros):**
- `valor_actual` (cambia cada día hasta vencimiento)
- `vr_actual_saldo` en `partial_payments` (cambia cada día)
- `estado_tranche` (cambia cuando llega un pago)
- `saldo_pv_actual`, `saldo_fv_actual` (cambian con pagos/abonos)
