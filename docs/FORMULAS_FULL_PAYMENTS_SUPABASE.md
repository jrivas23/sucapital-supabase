# Fórmulas Exactas — Migración FULL_PAYMENTS a Supabase
**Extraído de:** Registro_Operaciones_Template_PowerQuery.xlsx (fórmulas XML + verificación numérica)  
**Fecha:** 2026-04-14  
**Verificación:** 14/15 filas coinciden exacto. 1 fila (BE-7608/01) tiene `saldo_cobertura` hardcodeado manualmente.

---

## MAPA DE COLUMNAS: qué ingresa el usuario vs qué son fórmulas

| Col | Nombre | ¿Usuario ingresa? | Tipo en Supabase |
|-----|--------|-------------------|-----------------|
| A | `operation_number` | ❌ Fórmula (lookup) | Calcular al INSERT |
| B | `tranche_doc_number` | ✅ **SÍ** | columna normal (FK) |
| C | `payment_date` | ✅ **SÍ** | columna normal |
| D | `f_cobertura` | ❌ Fórmula (double lookup) | Calcular al INSERT |
| E | `pv_settled` | ❌ Fórmula (lookup) | Calcular al INSERT |
| F | `days_from_trade` | ❌ Fórmula | Calcular al INSERT |
| G | `buyer_rate_dec` | ❌ Fórmula (lookup) | Calcular al INSERT |
| H | `payout_to_buyer` | ❌ Fórmula | Calcular al INSERT |
| I | `saldo_cobertura` | ❌ Fórmula | Calcular al INSERT |
| J | `notes` | ✅ Opcional | columna normal (nullable) |

**El usuario solo ingresa 2 campos: `tranche_doc_number` + `payment_date`.**  
Todo lo demás se deriva automáticamente.

---

## FÓRMULAS CAMPO A CAMPO

---

### A — `operation_number`
**Excel:** `= XLOOKUP(tranche_doc_number, TRANCHES!F:F, TRANCHES!A:A)`

**Lógica:** Trae el número de operación al que pertenece el tranche.

**Supabase:** No necesita almacenarse como columna separada — es una FK indirecta a través del tranche. Calcular al INSERT:
```typescript
const tranche = await supabase
  .from('tranches')
  .select('operation_number')
  .eq('tranche_doc_number', tranche_doc_number)
  .single()
```

---

### D — `f_cobertura` (fecha de cobertura)
**Excel:** `= XLOOKUP(XLOOKUP(tranche_doc_number, TRANCHES!F:F, TRANCHES!B:B), DOCS!C:C, DOCS!F:F)`

**Lógica en dos pasos:**
1. `tranche_doc_number → TRANCHES → doc_number_original`
2. `doc_number_original → DOCS → cobertura`

Es la fecha límite de cobertura del documento original (= `expected_payment_date + 7 días`).

**Supabase — calcular al INSERT:**
```typescript
const tranche = await supabase
  .from('tranches')
  .select('doc_number_original')
  .eq('tranche_doc_number', tranche_doc_number)
  .single()

const doc = await supabase
  .from('docs')
  .select('cobertura')
  .eq('doc_number_original', tranche.doc_number_original)
  .single()

const f_cobertura = doc.cobertura  // ya calculada en docs como expected + 7 días
```

---

### E — `pv_settled` (capital principal liquidado)
**Excel:** `= XLOOKUP(tranche_doc_number, TRANCHES!F:F, TRANCHES!R:R)`

**Lógica:** Trae el `pv_buyer_pricing` del tranche — es exactamente lo que el comprador invirtió originalmente. Es el valor que se considera "pagado" en un pago total.

**Verificado:** BE-7539: `pv_buyer_pricing = 18,064,687.2014` = `pv_settled` ✅

**Supabase — calcular al INSERT:**
```typescript
const tranche = await supabase
  .from('tranches')
  .select('pv_buyer_pricing')
  .eq('tranche_doc_number', tranche_doc_number)
  .single()

const pv_settled = tranche.pv_buyer_pricing
```

> ⚠️ **Nota de negocio:** `pv_settled` siempre es igual a `pv_buyer_pricing`. Un pago total siempre liquida el 100% del capital invertido. Si se pagara menos, sería un abono parcial (va a `partial_payments`, no aquí).

---

### F — `days_from_trade`
**Excel:** `= IFERROR(payment_date - XLOOKUP(operation_number, OPERATIONS!A:A, OPERATIONS!B:B), "")`

**Lógica:** Días transcurridos desde `trade_date` de la operación hasta `payment_date`.

**Verificado en todas las filas** ✅

**Supabase — calcular al INSERT:**
```typescript
const operation = await supabase
  .from('operations')
  .select('trade_date')
  .eq('operation_number', operation_number)
  .single()

const days_from_trade = differenceInDays(payment_date, operation.trade_date)
```

> 💡 Alternativa: hacer el join directo `tranches → operations` para obtener `trade_date` en una sola consulta.

---

### G — `buyer_rate_dec`
**Excel:** `= IFERROR(XLOOKUP(tranche_doc_number, TRANCHES!F:F, TRANCHES!O:O), "")`

**Lógica:** Trae la tasa del comprador (en decimal) directamente del tranche.

**Supabase — calcular al INSERT:**
```typescript
const tranche = await supabase
  .from('tranches')
  .select('buyer_rate_dec')
  .eq('tranche_doc_number', tranche_doc_number)
  .single()
```

---

### H — `payout_to_buyer` (monto total girado al comprador)
**Excel exacto:** `= IF(OR(buyer_rate_dec="", days_from_trade="", pv_settled=""), "", FV(buyer_rate_dec, days_from_trade/365, 0, -pv_settled))`

**Fórmula financiera:**
```
payout_to_buyer = FV(buyer_rate_dec, days_from_trade/365, 0, -pv_settled)
               = pv_settled * (1 + buyer_rate_dec)^(days_from_trade / 365)
```

**Tipo de interés:** Compuesto (potencia).

**Lógica de negocio:** Es el monto que SuCapital le gira al comprador cuando la factura se paga. Incluye el capital (`pv_settled`) más la utilidad devengada en los días transcurridos desde que se hizo la operación hasta que pagaron la factura.

**Verificado en todas las filas** ✅

**Ejemplo verificado:**
- BE-7539: `18,064,687.20 * (1.18)^(9/365) = 18,138,563.05` ✅

**Supabase — calcular al INSERT:**
```typescript
const payout_to_buyer = pv_settled * Math.pow(1 + buyer_rate_dec, days_from_trade / 365)
// O equivalente en PostgreSQL:
-- pv_settled * POWER(1.0 + buyer_rate_dec, days_from_trade::FLOAT / 365.0)
```

---

### I — `saldo_cobertura` (interés del período de cobertura)
**Excel exacto:**
```
=IF(
  FV(buyer_rate_dec, (f_cobertura - payment_date)/365, 0, -payout_to_buyer) - payout_to_buyer > 0,
  FV(buyer_rate_dec, (f_cobertura - payment_date)/365, 0, -payout_to_buyer) - payout_to_buyer,
  0
)
```

**Fórmula financiera — con piso en 0:**
```
dias_cobertura  = f_cobertura - payment_date
saldo_cobertura = MAX(0, payout_to_buyer * (1 + buyer_rate_dec)^(dias_cobertura/365) - payout_to_buyer)
```

**Lógica de negocio:** Es el interés adicional que acumula el pago desde el día en que se recibió hasta la fecha de cobertura. Representa el margen de tiempo que protege al comprador si la factura paga antes del vencimiento de cobertura.

- Si paga antes de `f_cobertura` → `dias_cobertura > 0` → `saldo_cobertura > 0`
- Si paga exactamente en `f_cobertura` → `dias_cobertura = 0` → `saldo_cobertura = 0`
- Si paga **después** de `f_cobertura` → `dias_cobertura < 0` → resultado negativo → Excel lo clava en **0**

> ⚠️ **Corrección vs documentación anterior:** La fórmula tiene un `IF(...>0, ..., 0)` que actúa como `MAX(0, ...)`. El valor nunca puede ser negativo. Documentación anterior era incompleta.

> ✅ **BE-7608/01:** El valor 52,797.58 de esta fila NO está hardcodeado — tiene la misma fórmula IF. La nota anterior sobre "corrección manual histórica" era incorrecta. Verificado 14/14 filas con fórmula consistente.

**Supabase — calcular al INSERT:**
```typescript
const dias_cobertura  = differenceInDays(f_cobertura, payment_date)
const saldo_cobertura = Math.max(
  0,
  payout_to_buyer * Math.pow(1 + buyer_rate_dec, dias_cobertura / 365) - payout_to_buyer
)
// O en PostgreSQL:
-- GREATEST(0, payout_to_buyer * POWER(1.0 + buyer_rate_dec, dias_cobertura::FLOAT / 365.0) - payout_to_buyer)
```

---

## FLUJO COMPLETO DEL INSERT en `full_payments`

El usuario ingresa solo `tranche_doc_number` + `payment_date`. La función de servidor calcula todo en este orden:

```typescript
async function registrarPagoTotal(tranche_doc_number: string, payment_date: Date, notes?: string) {

  // 1. Obtener datos del tranche (una sola consulta con join)
  const { data: tranche } = await supabase
    .from('tranches')
    .select(`
      operation_number,
      doc_number_original,
      pv_buyer_pricing,
      buyer_rate_dec,
      operations!inner(trade_date),
      docs!inner(cobertura)
    `)
    .eq('tranche_doc_number', tranche_doc_number)
    .single()

  // 2. Calcular campos derivados
  const days_from_trade   = differenceInDays(payment_date, tranche.operations.trade_date)
  const pv_settled        = tranche.pv_buyer_pricing
  const buyer_rate_dec    = tranche.buyer_rate_dec
  const f_cobertura       = tranche.docs.cobertura
  const dias_cobertura    = differenceInDays(f_cobertura, payment_date)

  const payout_to_buyer   = pv_settled * Math.pow(1 + buyer_rate_dec, days_from_trade / 365)
  const saldo_cobertura   = Math.max(
    0,
    payout_to_buyer * Math.pow(1 + buyer_rate_dec, dias_cobertura / 365) - payout_to_buyer
  )

  // 3. INSERT
  await supabase.from('full_payments').insert({
    operation_number:   tranche.operation_number,
    tranche_doc_number,
    payment_date,
    f_cobertura,
    pv_settled,
    days_from_trade,
    buyer_rate_dec,
    payout_to_buyer,
    saldo_cobertura,
    notes: notes ?? null
  })
}
```

---

## TABLA SQL en Supabase

```sql
CREATE TABLE full_payments (
  id                    SERIAL PRIMARY KEY,
  operation_number      INT NOT NULL REFERENCES operations(operation_number),
  tranche_doc_number    TEXT NOT NULL UNIQUE REFERENCES tranches(tranche_doc_number),
  payment_date          DATE NOT NULL,
  f_cobertura           DATE NOT NULL,         -- expected_payment_date + 7 días del doc
  pv_settled            NUMERIC(18,4) NOT NULL, -- = pv_buyer_pricing del tranche
  days_from_trade       INT NOT NULL,           -- payment_date - trade_date
  buyer_rate_dec        NUMERIC(10,8) NOT NULL, -- tasa del comprador en decimal
  payout_to_buyer       NUMERIC(18,4) NOT NULL, -- pv_settled * (1+r)^(days/365)
  saldo_cobertura       NUMERIC(18,6),          -- interés del período de cobertura
  notes                 TEXT,
  created_at            TIMESTAMPTZ DEFAULT NOW(),

  -- Restricción: solo puede haber UN pago total por tranche
  CONSTRAINT uq_full_payment_tranche UNIQUE (tranche_doc_number)
);
```

> ⚠️ **Restricción clave:** `tranche_doc_number` es UNIQUE en `full_payments`. Un tranche solo puede tener un pago total. Si ya existe → error de duplicado → la app debe rechazarlo y mostrar mensaje al usuario.

---

## NOTA SOBRE DATOS HISTÓRICOS

**BE-7608/01 — saldo_cobertura:** El valor 52,797.58 está calculado por la fórmula IF estándar, no hardcodeado. La documentación anterior era incorrecta. La fórmula es consistente en las 14/14 filas. No hay excepciones pendientes.

**Fórmula verificada:** `MAX(0, payout_to_buyer * (1+r)^(dias_cobertura/365) - payout_to_buyer)` — el piso en 0 aplica cuando el pago llega después de `f_cobertura`.
