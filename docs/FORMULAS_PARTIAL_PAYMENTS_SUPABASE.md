# Fórmulas Exactas — Migración PARTIAL_PAYMENTS a Supabase
**Extraído de:** Registro_Operaciones_Template_PowerQuery.xlsx (fórmulas XML + verificación numérica)
**Fecha:** 2026-04-28
**Verificación:** 21/21 filas coinciden exacto. 3 tranches cerrados: invariante Σ cuadra al diezmilésimo.

---

## MAPA DE COLUMNAS: qué ingresa el usuario vs qué son fórmulas

| Col | Nombre | ¿Usuario ingresa? | Tipo en Supabase |
|-----|--------|-------------------|-----------------|
| A | `operation_number` | NO — lookup | Calcular al INSERT |
| B | `tranche_doc_number` | **SÍ** | FK → tranches |
| C | `payment_date` | **SÍ** | DATE |
| D | `saldo inicial fv` | NO — encadenado | Calcular al INSERT |
| E | `saldo inicial pv` | NO — encadenado | Calcular al INSERT |
| F | `days_from_trade` | NO — fórmula | Calcular al INSERT |
| G | `buyer_rate_dec` | NO — lookup | Calcular al INSERT |
| H | `notes` | Opcional | TEXT nullable |
| I | `abono` | **SÍ** (modo estándar) / **calculado** (modo remate) | NUMERIC(18,2) |
| J | `pv_abono` | NO — fórmula | Calcular al INSERT |
| K | `DIAS_TRANCHE` | NO — lookup | = `days_pricing` del tranche |
| L | `FV_ABONO` | NO — fórmula | Calcular al INSERT |
| M | `SALDO_FV_FACTURA` | NO — fórmula | Calcular al INSERT |
| N | `SALDO_PV` | NO — fórmula | Calcular al INSERT |
| O | `vr_actual_saldo` | NO — dinámica | Calcular en VIEW (cambia diario) |
| P | `remate` | NO — derivado | BOOLEAN, Calcular al INSERT |

**El usuario ingresa 3 campos:** `tranche_doc_number` + `payment_date` + `abono`.
**Excepción remate:** en el abono de cierre, `abono` se calcula (no lo ingresa el usuario — ver sección 3).

---

## DATOS DE REFERENCIA (tranches verificados)

| tranche_doc_number | fv_portion | pv_buyer_pricing | days_pricing | buyer_rate_dec | trade_date |
|---|---|---|---|---|---|
| BE-7540/02 | 7,005,770.9707 | 6,864,260.7129 | 45 | 0.18 | 2026-02-28 |
| BE-7545/01 | 38,421,703.3622 | 37,645,619.5921 | 45 | 0.18 | 2026-02-28 |
| BE-7545/02 | 18,865,396.6379 | 18,484,332.6333 | 45 | 0.18 | 2026-02-28 |
| BE-7586 | 22,755,000.0000 | 22,275,158.3760 | 47 | 0.18 | 2026-03-04 |

---

## 1. FÓRMULAS — MODO ESTÁNDAR (todos los abonos excepto el de cierre)

El usuario ingresa el monto de cash recibido (`abono`). El sistema deriva todo lo demás.

```
days_from_trade = payment_date - trade_date

pv_abono = abono / (1 + buyer_rate_dec)^(days_from_trade / 365)

fv_abono = pv_abono × (1 + buyer_rate_dec)^(days_pricing / 365)

saldo_ini_fv = fv_portion              (si es el primer abono del tranche)
             = saldo_fv del abono anterior  (si seq > 1)

saldo_ini_pv = pv_buyer_pricing        (si es el primer abono del tranche)
             = saldo_pv del abono anterior  (si seq > 1)

saldo_fv = saldo_ini_fv - fv_abono

saldo_pv = saldo_ini_pv - pv_abono

remate = FALSE
```

---

## 2. FÓRMULAS — MODO REMATE (abono de cierre del tranche)

**El "sobrante" o remate NO es una fórmula distinta — es la misma fórmula aplicada al revés.**

En el abono de cierre, el sistema fija `pv_abono = saldo_ini_pv` (el PV restante exacto) y deriva los demás valores, incluido el `abono` (cash a recibir). El resultado es que saldo_fv y saldo_pv quedan exactamente en cero.

```
-- Entrada: el sistema determina que este abono cierra el tranche
pv_abono = saldo_ini_pv                    ← PV restante (no se descuenta abono)

fv_abono = pv_abono × (1 + r)^(days_pricing / 365)
         = saldo_ini_fv                    ← FV restante (exactamente)

abono    = pv_abono × (1 + r)^(days_from_trade / 365)
                                           ← Cash real a recibir del pagador

saldo_fv = saldo_ini_fv - fv_abono = 0
saldo_pv = saldo_ini_pv - pv_abono = 0

remate   = TRUE
```

**Diferencia con modo estándar:**

| | Modo estándar | Modo remate |
|---|---|---|
| Entrada | `abono` (cash recibido) | Ninguna adicional — sistema detecta cierre |
| Primer cálculo | `pv_abono = abono / (1+r)^(d/365)` | `pv_abono = saldo_ini_pv` |
| `fv_abono` | `pv_abono × (1+r)^(DT/365)` | `= saldo_ini_fv` (idéntica fórmula, mismo resultado) |
| `abono` | Dado por usuario | `= pv_abono × (1+r)^(d/365)` (calculado) |
| `saldo_fv` | `saldo_ini_fv - fv_abono` (puede ser > 0) | `= 0` exacto |
| `saldo_pv` | `saldo_ini_pv - pv_abono` (puede ser > 0) | `= 0` exacto |

---

## 3. CUÁNDO APLICAR MODO REMATE

El modo remate se aplica cuando el pagador liquida el saldo completo restante. La app detecta esto de dos formas:

**Forma A — El usuario marca explícitamente que es el último pago.**

**Forma B — Tras calcular con modo estándar, `ABS(saldo_pv) < 500` (tolerancia de cierre).**
En ese caso, recalcular con modo remate para dejar saldo exactamente en cero.

---

## 4. CASO ESPECIAL — PAGO EN FECHA EXACTA DE VENCIMIENTO

Cuando `payment_date = trade_date + days_pricing` (días = DT = days_pricing):

```
fv_abono = abono    (exactamente igual)
```

Porque: `pv_abono × (1+r)^(DT/365)` y `abono = pv_abono × (1+r)^(DT/365)` son la misma operación.
No es un caso especial de fórmula — es una consecuencia natural cuando el pago ocurre justo en la fecha de pricing.

Verificado en BE-7545/02 (filas 21 y 22): days=45, DT=45 → fv_abono = abono ✅

---

## 5. INVARIANTE MATEMÁTICA — VERIFICADA

```
Σ fv_abono = fv_portion           (al cerrar el tranche)
Σ pv_abono = pv_buyer_pricing     (al cerrar el tranche)
```

Si los abonos cierran el tranche, PV y FV cuadran automáticamente.
No requiere reconciliación separada.

**Verificación contra Excel (3 tranches cerrados):**

| Tranche | Σ fv_abono | fv_portion | Diff | Σ pv_abono | pv_buyer_pricing | Diff |
|---|---|---|---|---|---|---|
| BE-7586 | 22,755,000.0000 | 22,755,000.0000 | 0.0000 ✅ | 22,275,158.3761 | 22,275,158.3760 | 0.0001 ✅ |
| BE-7545/01 | 38,421,703.3622 | 38,421,703.3622 | 0.0000 ✅ | 37,645,619.5922 | 37,645,619.5921 | 0.0001 ✅ |
| BE-7540/02 | 7,005,770.9708 | 7,005,770.9707 | 0.0001 ✅ | 6,864,260.7129 | 6,864,260.7129 | 0.0000 ✅ |

Tolerancia máxima observada: 0.0001 (un diezmilésimo de peso). Dentro del margen de NUMERIC(18,4).

---

## 6. VERIFICACIÓN FILA A FILA (21/21)

Todas las filas verifican `pv_abono = abono / (1+r)^(d/365)` y `fv_abono = pv_abono × (1+r)^(DT/365)`.

| Fila | Tranche | payment_date | days | abono | pv_abono | fv_abono | Remate | pv ✅ | fv ✅ |
|---|---|---|---|---|---|---|---|---|---|
| 2 | BE-7540/02 | 2026-03-09 | 9 | 225,982.70 | 225,062.30 | 229,702.07 | — | ✅ | ✅ |
| 3 | BE-7540/02 | 2026-03-09 | 9 | 192,493.37 | 191,709.38 | 195,661.56 | — | ✅ | ✅ |
| 4 | BE-7545/01 | 2026-03-09 | 9 | 32,040,721.76 | 31,910,224.35 | 32,568,070.00 | — | ✅ | ✅ |
| 5 | BE-7540/02 | 2026-03-09 | 9 | 399,185.35 | 397,559.53 | 405,755.42 | — | ✅ | ✅ |
| 6 | BE-7545/01 | 2026-03-13 | 13 | 5,769,305.45 | 5,735,395.25 | 5,853,633.36 | ✅ REMATE | ✅ | ✅ |
| 7 | BE-7540/02 | 2026-03-13 | 13 | 744,079.26 | 739,705.79 | 754,955.21 | — | ✅ | ✅ |
| 8 | BE-7586 | 2026-03-13 | 9 | 9,631,467.55 | 9,592,239.92 | 9,798,871.72 | — | ✅ | ✅ |
| 9 | BE-7540/02 | 2026-03-13 | 13 | 62,511.00 | 62,143.58 | 63,424.70 | — | ✅ | ✅ |
| 10 | BE-7540/02 | 2026-03-13 | 13 | 270,206.00 | 268,617.81 | 274,155.51 | — | ✅ | ✅ |
| 11 | BE-7586 | 2026-03-18 | 14 | 7,895,485.02 | 7,845,519.31 | 8,014,524.02 | — | ✅ | ✅ |
| 12 | BE-7540/02 | 2026-03-21 | 21 | 544,845.00 | 539,681.20 | 550,807.01 | — | ✅ | ✅ |
| 13 | BE-7540/02 | 2026-03-23 | 23 | 322,266.00 | 318,922.34 | 325,497.08 | — | ✅ | ✅ |
| 14 | BE-7540/02 | 2026-03-25 | 25 | 194,762.32 | 192,566.84 | 196,536.70 | — | ✅ | ✅ |
| 15 | BE-7586 | 2026-03-30 | 26 | 2,079,630.77 | 2,055,255.75 | 2,099,529.16 | — | ✅ | ✅ |
| 16 | BE-7540/02 | 2026-03-30 | 30 | 19,898.39 | 19,629.53 | 20,034.20 | — | ✅ | ✅ |
| 17 | BE-7586 | 2026-04-13 | 40 | 2,833,067.94 | 2,782,143.39 | 2,842,075.10 | ✅ REMATE | ✅ | ✅ |
| 18 | BE-7540/02 | 2026-04-13 | 44 | 9,007.15 | 8,829.22 | 9,011.24 | — | ✅ | ✅ |
| 19 | BE-7540/02 | 2026-04-13 | 44 | 3,978,425.78 | 3,899,833.20 | 3,980,230.26 | ✅ REMATE | ✅ | ✅ |
| 20 | BE-7545/02 | 2026-04-13 | 44 | 1,177,160.72 | 1,153,906.28 | 1,177,694.65 | — | ✅ | ✅ |
| 21 | BE-7545/02 | 2026-04-14 | 45 | 116,164.45 | 113,818.03 | 116,164.45 | — | ✅ | ✅ |
| 22 | BE-7545/02 | 2026-04-14 | 45 | 519,778.72 | 509,279.66 | 519,778.72 | — | ✅ | ✅ |

---

## 7. IMPLEMENTACIÓN TypeScript — FUNCIÓN INSERT

```typescript
async function registrarAbonoParcial(
  tranche_doc_number: string,
  payment_date: Date,
  abono: number,          // modo estándar: cash recibido
  es_remate: boolean,     // true = cerrar el tranche con este abono
  notes?: string
) {

  // 1. Obtener datos del tranche
  const { data: tranche } = await supabase
    .from('tranches')
    .select(`
      operation_number,
      pv_buyer_pricing,
      fv_input,
      buyer_rate_dec,
      days_pricing,
      operations!inner(trade_date)
    `)
    .eq('tranche_doc_number', tranche_doc_number)
    .single()

  const r   = tranche.buyer_rate_dec
  const DT  = tranche.days_pricing

  // 2. Obtener el abono anterior (si existe) para encadenar
  const { data: prev } = await supabase
    .from('partial_payments')
    .select('seq, saldo_fv, saldo_pv')
    .eq('tranche_doc_number', tranche_doc_number)
    .order('seq', { ascending: false })
    .limit(1)
    .maybeSingle()

  const seq         = prev ? prev.seq + 1 : 1
  const saldo_ini_fv = prev ? prev.saldo_fv : tranche.fv_input
  const saldo_ini_pv = prev ? prev.saldo_pv : tranche.pv_buyer_pricing

  // 3. Calcular días
  const days_from_trade = differenceInDays(payment_date, tranche.operations.trade_date)

  // 4. Calcular según modo
  let pv_abono: number
  let fv_abono: number
  let abono_final: number

  if (es_remate) {
    // Modo remate: fijar pv_abono = saldo restante y derivar abono
    pv_abono    = saldo_ini_pv
    fv_abono    = saldo_ini_fv   // = pv_abono * (1+r)^(DT/365) — exactamente igual
    abono_final = pv_abono * Math.pow(1 + r, days_from_trade / 365)
  } else {
    // Modo estándar: abono dado, derivar pv y fv
    pv_abono    = abono / Math.pow(1 + r, days_from_trade / 365)
    fv_abono    = pv_abono * Math.pow(1 + r, DT / 365)
    abono_final = abono
  }

  const saldo_fv = saldo_ini_fv - fv_abono
  const saldo_pv = saldo_ini_pv - pv_abono
  const remate   = es_remate || Math.abs(saldo_pv) < 500

  // 5. INSERT
  await supabase.from('partial_payments').insert({
    operation_number:  tranche.operation_number,
    tranche_doc_number,
    seq,
    payment_date,
    abono:             abono_final,
    days_from_trade,
    pv_abono,
    fv_abono,
    saldo_ini_fv,
    saldo_ini_pv,
    saldo_fv,
    saldo_pv,
    remate,
    notes: notes ?? null
  })
}
```

---

## 8. `vr_actual_saldo` — CAMPO DINÁMICO EN VIEW

No se almacena. Se recalcula en cada consulta.

```sql
-- En VIEW tranches_enriched, subquery del último abono:
last_partial AS (
  SELECT DISTINCT ON (tranche_doc_number)
    tranche_doc_number,
    saldo_fv,
    saldo_pv,
    payment_date,
    buyer_rate_dec
  FROM partial_payments
  ORDER BY tranche_doc_number, seq DESC
)

-- vr_actual_saldo:
ROUND(
  lp.saldo_fv * POWER(1.0 + lp.buyer_rate_dec,
    (CURRENT_DATE - lp.payment_date)::FLOAT / 365.0),
  4
) AS vr_actual_saldo
```

Crece cada día con interés compuesto desde la fecha del último abono.

---

## 9. REGLAS DE NEGOCIO CRÍTICAS

1. Un tranche no puede tener registros en `full_payments` Y `partial_payments` simultáneamente.
2. `full_payments.tranche_doc_number` es UNIQUE — un solo pago total por tranche.
3. El `seq` de los abonos es secuencial y sin huecos — el encadenamiento depende del orden.
4. El `saldo_ini_fv` del abono N+1 debe ser exactamente el `saldo_fv` del abono N.
5. `remate = TRUE` cierra el tranche — no se pueden insertar más abonos después.
6. Si `ABS(saldo_pv) < 500` después de un abono estándar, convertir automáticamente a remate para dejar saldo en cero exacto.

---

## 10. NOTAS PARA AGENTES

- La fórmula es **una sola**: `pv = abono/(1+r)^(d/365)` y `fv = pv*(1+r)^(DT/365)`. El modo remate no es una fórmula diferente — solo cambia el punto de entrada (pv_abono en lugar de abono).
- **NUNCA** recalcular `saldo_ini_fv` o `saldo_ini_pv` de un abono ya insertado. Rompe todos los abonos posteriores.
- **NUNCA** usar interés simple. `vr_actual_saldo` y todos los cálculos son interés compuesto.
- La base de días es siempre **365**. Nunca 360.
- `buyer_rate_dec` se lee del tranche — no recalcular desde `buyer_rate_annual_pct` en el momento del INSERT de cada abono.
