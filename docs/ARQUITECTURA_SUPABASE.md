# Arquitectura de Base de Datos — Migración a Supabase
**Sistema:** Struktura / SuCapital — Gestión de Operaciones de Factoring  
**Fuente:** Registro_Operaciones_Template_PowerQuery.xlsx + Maestro Operaciones v0.xlsm  
**Preparado para:** Claude Code (Visual Studio Code)  
**Fecha:** 2026-04-14

---

## RESUMEN EJECUTIVO

El sistema actual en Excel tiene **4 capas**:
1. **Tablas fuente (INPUT)** → se convierten en tablas de Supabase con INSERT desde la app/macro
2. **Hojas de control** → se convierten en tablas de Supabase (snapshots, uso de disponibilidad)
3. **Power Query (ETL)** → se convierten en **VIEWS** o funciones en Supabase (PostgreSQL)
4. **Reportes PDF** → se generan desde la web app consumiendo las views

La macro VBA `CargarOperacion` se debe reimplementar como una **API Route / Server Action** en la web app que ejecute los mismos INSERTs en el mismo orden.

---

## PARTE 1: TABLAS BASE (equivalente a tablas fuente Excel)

---

### 1. `counterparties` — Maestro de Terceros
**Origen:** hoja COUNTERPARTIES  
**Descripción:** Compradores, vendedores y pagadores del sistema.

```sql
CREATE TABLE counterparties (
  tax_id          BIGINT PRIMARY KEY,        -- NIT o cédula (sin DV)
  dv              SMALLINT,                  -- Dígito de verificación (nullable)
  person_type     VARCHAR(2) CHECK (person_type IN ('PN','PJ')),  -- Persona Natural / Jurídica
  legal_name      TEXT NOT NULL,
  email_main      TEXT,
  cell_main       TEXT,
  is_buyer        BOOLEAN DEFAULT false,
  is_seller       BOOLEAN DEFAULT false,
  is_payer        BOOLEAN DEFAULT false,
  status          VARCHAR(10) DEFAULT 'active' CHECK (status IN ('active','inactive')),
  created_at      TIMESTAMPTZ DEFAULT NOW()
);
```

---

### 2. `operations` — Operaciones de Compra de Cartera
**Origen:** hoja OPERATIONS  
**Descripción:** Cada operación es una compra de cartera. Una operación puede tener múltiples documentos (facturas) y múltiples tranches (inversionistas).

```sql
CREATE TABLE operations (
  operation_number        SERIAL PRIMARY KEY,         -- OP-000001, OP-000002...
  trade_date              DATE NOT NULL,               -- Fecha de negociación
  seller_tax_id           BIGINT REFERENCES counterparties(tax_id),   -- Quién vende las facturas
  payer_tax_id            BIGINT REFERENCES counterparties(tax_id),   -- Quién paga las facturas (deudor)
  deal_discount_monthly_pct NUMERIC(6,4) NOT NULL,    -- Tasa de descuento mensual (%)
  deal_rate_annual_ea     NUMERIC(10,8) NOT NULL,      -- Tasa anual EA equivalente (decimal)
  day_count_basis         SMALLINT DEFAULT 365,
  currency                VARCHAR(3) DEFAULT 'COP',
  status                  VARCHAR(10) DEFAULT 'active' CHECK (status IN ('draft','active','closed')),
  notes                   TEXT,
  created_at              TIMESTAMPTZ DEFAULT NOW()
);
```

**Campo calculado en Excel → lógica en DB:**
- `deal_rate_annual_ea` = `(1 + deal_discount_monthly_pct/100)^12 - 1`  
  → Se puede calcular en la app al insertar, o como columna GENERATED.

---

### 3. `docs` — Facturas / Documentos por Operación
**Origen:** hoja DOCS  
**Descripción:** Cada factura o documento asociado a una operación.

```sql
CREATE TABLE docs (
  id                    SERIAL PRIMARY KEY,
  operation_number      INT NOT NULL REFERENCES operations(operation_number),
  doc_type              VARCHAR(20) DEFAULT 'factura' 
                          CHECK (doc_type IN ('factura','pagare','cheque','contrato','otro')),
  doc_number_original   TEXT NOT NULL UNIQUE,          -- Ej: BE-7539
  issue_date            DATE,                          -- Fecha de emisión de la factura
  expected_payment_date DATE,                          -- Fecha esperada de pago por el deudor
  cobertura             DATE,                          -- expected_payment_date + 7 días (margen)
  fv_total              NUMERIC(18,2) NOT NULL,        -- Valor facial total de la factura (FV)
  created_at            TIMESTAMPTZ DEFAULT NOW()
);
```

**Campo calculado:**
- `cobertura` = `expected_payment_date + INTERVAL '7 days'`  
  → La macro VBA lo calcula como `expected + 7`. En Supabase puede ser columna GENERATED o calculada en la app.

---

### 4. `tranches` — Tramos de Inversión por Comprador
**Origen:** hoja TRANCHES  
**Descripción:** Cada tranche es la porción de una factura asignada a un comprador específico. Es la tabla más importante del sistema.

```sql
CREATE TABLE tranches (
  id                        SERIAL PRIMARY KEY,
  operation_number          INT NOT NULL REFERENCES operations(operation_number),
  doc_number_original       TEXT NOT NULL REFERENCES docs(doc_number_original),
  row_seq                   INT,                         -- Secuencia interna (negativo en Excel)
  split_count               INT DEFAULT 1,              -- Cuántos splits tiene este doc
  tranche_index             INT DEFAULT 1,              -- Índice del split (1, 2, 3...)
  tranche_doc_number        TEXT NOT NULL UNIQUE,        -- Ej: BE-7539, BE-7540/01, BE-7540/02
  buyer_tax_id              BIGINT NOT NULL REFERENCES counterparties(tax_id),
  buyer_rate_annual_pct     NUMERIC(6,2) NOT NULL,       -- Tasa del comprador (% anual, Ej: 18)
  allocation_basis          VARCHAR(2) DEFAULT 'FV' CHECK (allocation_basis IN ('PV','FV')),
  pv_input                  NUMERIC(18,2),               -- Si allocation_basis = PV
  fv_input                  NUMERIC(18,2),               -- Si allocation_basis = FV
  trade_date                DATE NOT NULL,               -- Heredado de la operación
  max_payment_date          DATE NOT NULL,               -- Fecha máx de pago (pricing)
  origen_inversion          VARCHAR(20) DEFAULT 'NUEVO' CHECK (origen_inversion IN ('NUEVO','REINVERSION')),
  uso_id_ref                TEXT REFERENCES uso_disponibilidad(uso_id),  -- FK si es REINVERSION
  notes                     TEXT,
  created_at                TIMESTAMPTZ DEFAULT NOW(),

  -- CAMPOS CALCULADOS (en Excel son fórmulas, aquí son GENERATED o calculados en views)
  days_pricing              INT GENERATED ALWAYS AS (max_payment_date - trade_date) STORED,
  buyer_rate_dec            NUMERIC(10,8) GENERATED ALWAYS AS (buyer_rate_annual_pct / 100.0) STORED
);
```

**Campos calculados que viven como VIEW o función:**
| Campo Excel | Fórmula | Implementación Supabase |
|---|---|---|
| `fv_portion` | `fv_input` (si FV) o `pv_input * (1 + rate)^(days/365)` | VIEW `tranches_enriched` |
| `pv_buyer_pricing` | `fv_portion / (1 + buyer_rate)^(days/365)` | VIEW `tranches_enriched` |
| `pv_deal_pricing` | `fv_portion / (1 + deal_rate)^(days/365)` | VIEW `tranches_enriched` |
| `commission_pricing` | `pv_buyer_pricing - pv_deal_pricing` | VIEW `tranches_enriched` |
| `Estado Tranche` | Si tiene pago total → CERRADO, abono parcial → PARCIAL, nada → VIGENTE | VIEW `tranches_enriched` |
| `Saldo PV Actual` | `pv_buyer_pricing - sum(pv_pagado + pv_abonado)` | VIEW `tranches_enriched` |
| `Saldo FV Actual` | FV - pagos aplicados | VIEW `tranches_enriched` |
| `utilidad_devengada` | `fv * rate * days_transcurridos / 365` | VIEW `tranches_enriched` |

---

### 5. `full_payments` — Pagos Totales (Factura Pagada al 100%)
**Origen:** hoja full.PAYMENTS

```sql
CREATE TABLE full_payments (
  id                    SERIAL PRIMARY KEY,
  operation_number      INT NOT NULL REFERENCES operations(operation_number),
  tranche_doc_number    TEXT NOT NULL REFERENCES tranches(tranche_doc_number),
  payment_date          DATE NOT NULL,
  fecha_cobertura       DATE,                         -- Fecha de cobertura aplicada
  pv_settled            NUMERIC(18,2) NOT NULL,       -- Capital principal pagado (PV)
  days_from_trade       INT,                          -- Días desde trade_date hasta pago
  notes                 TEXT,
  created_at            TIMESTAMPTZ DEFAULT NOW(),

  -- CAMPO CALCULADO
  -- payout_to_buyer = pv_settled * (1 + buyer_rate)^(days/365)
  -- Se calcula en la VIEW pagos_consolidados
  payout_to_buyer       NUMERIC(18,2),                -- Monto total girado al comprador (FV real)
  saldo_cobertura       NUMERIC(18,2)                 -- Diferencial de cobertura
);
```

**Campos calculados:**
- `days_from_trade` = `payment_date - trade_date` (lookup de TRANCHES)
- `payout_to_buyer` = `pv_settled * (1 + buyer_rate_dec)^(days_from_trade/365)`
- `saldo_cobertura` = diferencial entre fecha cobertura y pago real

---

### 6. `partial_payments` — Abonos Parciales
**Origen:** hoja partial.PAYMENTS

```sql
CREATE TABLE partial_payments (
  id                      SERIAL PRIMARY KEY,
  operation_number        INT NOT NULL REFERENCES operations(operation_number),
  tranche_doc_number      TEXT NOT NULL REFERENCES tranches(tranche_doc_number),
  payment_date            DATE NOT NULL,
  abono                   NUMERIC(18,2) NOT NULL,     -- Monto del abono recibido (FV parcial)
  notes                   TEXT,
  created_at              TIMESTAMPTZ DEFAULT NOW(),

  -- CAMPOS CALCULADOS (en VIEW)
  -- saldo_inicial_fv, saldo_inicial_pv: saldo antes del abono
  -- pv_abono: valor presente del abono
  -- days_tranche: días desde trade hasta este abono
  -- fv_abono: proyección FV del abono
  -- saldo_fv_factura, saldo_pv: saldo después del abono
  -- vr_actual_saldo: valor actual del saldo restante
  -- remate: flag si este abono cierra el tranche
  remate                  BOOLEAN DEFAULT false       -- Si este abono cierra el tranche
);
```

---

### 7. `availability_adjustments` — Ajustes de Disponibilidad
**Origen:** hoja ajustes.disponibilidad  
**Descripción:** GMF, giros directos, y otros ajustes manuales.

```sql
CREATE TABLE availability_adjustments (
  id                    SERIAL PRIMARY KEY,
  operation_number      INT REFERENCES operations(operation_number),
  tranche_doc_number    TEXT REFERENCES tranches(tranche_doc_number),
  payment_date          DATE NOT NULL,
  buyer_tax_id          BIGINT NOT NULL REFERENCES counterparties(tax_id),
  amount                NUMERIC(18,2) NOT NULL,        -- Monto del ajuste
  concepto              TEXT NOT NULL,                 -- 'GMF', 'GIRO DIRECTO', etc.
  tipo_ajuste           VARCHAR(20) CHECK (tipo_ajuste IN ('UTILIDAD','CAPITAL')),
  afecta_utilidad       BOOLEAN DEFAULT true,          -- GMF=true, GIRO DIRECTO=false
  notes                 TEXT,
  created_at            TIMESTAMPTZ DEFAULT NOW()
);
```

**Regla de negocio crítica:**
- `afecta_utilidad = true` (GMF): se suma a utilidad del comprador
- `afecta_utilidad = false` (GIRO DIRECTO): es capital nuevo, NO afecta utilidad

---

### 8. `snapshots_disponibilidad` — Cortes de Disponibilidad
**Origen:** hoja SNAPSHOT_DISPONIBILIDAD  
**Descripción:** Fotos periódicas de la disponibilidad fijada por comprador. Son la base para calcular reinversiones.

```sql
CREATE TABLE snapshots_disponibilidad (
  snapshot_id           TEXT PRIMARY KEY,              -- Ej: SNP-001, SNP-007
  fecha_corte           DATE NOT NULL,
  buyer_tax_id          BIGINT NOT NULL REFERENCES counterparties(tax_id),
  snapshot_anterior     TEXT REFERENCES snapshots_disponibilidad(snapshot_id),
  saldo_snp_anterior    NUMERIC(18,2) DEFAULT 0,
  pagos_periodo         NUMERIC(18,2) DEFAULT 0,       -- Pagos totales en el período
  abonos_periodo        NUMERIC(18,2) DEFAULT 0,       -- Abonos parciales en el período
  ajustes_periodo       NUMERIC(18,2) DEFAULT 0,       -- Ajustes netos en el período
  usos_snp_anterior     NUMERIC(18,2) DEFAULT 0,       -- Uso de disponibilidad snapshot anterior
  -- CAMPOS CALCULADOS (pueden ser GENERATED o en VIEW):
  -- DISPONIBLE_BRUTO = saldo_snp_anterior + pagos + abonos + ajustes
  -- SALDO_NETO_ANTERIOR = saldo_snp_anterior - usos_snp_anterior
  -- TOTAL_DISPONIBLE = DISPONIBLE_BRUTO
  total_disponible      NUMERIC(18,2),                 -- Disponibilidad total fijada en este snapshot
  total_usado_este_snp  NUMERIC(18,2) DEFAULT 0,       -- Cuánto se usó de este snapshot
  -- SALDO_ACTUAL = total_disponible - total_usado
  estado                VARCHAR(10) DEFAULT 'ACTIVO' CHECK (estado IN ('ACTIVO','CERRADO')),
  fecha_cierre          DATE,
  notas                 TEXT,
  created_at            TIMESTAMPTZ DEFAULT NOW()
);
```

---

### 9. `uso_disponibilidad` — Registro de Uso de Disponibilidad (Reinversiones)
**Origen:** hoja USO_DISPONIBILIDAD  
**Descripción:** Cada vez que un comprador reinvierte su disponibilidad en un nuevo tranche.

```sql
CREATE TABLE uso_disponibilidad (
  uso_id                TEXT PRIMARY KEY,              -- Ej: USO-001, USO-023
  fecha_uso             DATE NOT NULL,
  snapshot_id           TEXT NOT NULL REFERENCES snapshots_disponibilidad(snapshot_id),
  buyer_tax_id          BIGINT NOT NULL REFERENCES counterparties(tax_id),
  tranche_destino       TEXT,                          -- tranche_doc_number destino
  operation_destino     INT REFERENCES operations(operation_number),
  monto_usado_pv        NUMERIC(18,2) NOT NULL,        -- Capital usado (PV)
  tipo_uso              TEXT DEFAULT 'REINVERSION',
  gmf                   NUMERIC(18,2),                 -- GMF aplicado al giro
  -- CAMPOS CALCULADOS (en VIEW):
  -- saldo_antes: disponibilidad antes de este uso
  -- saldo_despues: disponibilidad después
  notas                 TEXT,
  created_at            TIMESTAMPTZ DEFAULT NOW()
);
```

**Nota FK circular:** `tranches.uso_id_ref` → `uso_disponibilidad.uso_id`, y `uso_disponibilidad.tranche_destino` → `tranches.tranche_doc_number`. Manejar con DEFERRABLE o insertar en el orden correcto (primero uso, luego tranche).

---

### 10. `snapshot_comisiones` — Control de Comisiones
**Origen:** hoja SNAPSHOT_COMISIONES

```sql
CREATE TABLE snapshot_comisiones (
  id                    SERIAL PRIMARY KEY,
  snapshot_id           TEXT REFERENCES snapshots_disponibilidad(snapshot_id),
  periodo               TEXT,                          -- Ej: '2026-03'
  comision_total        NUMERIC(18,2),
  struktura_60pct       NUMERIC(18,2),                 -- 60% para Struktura
  sucapital_40pct       NUMERIC(18,2),                 -- 40% para SuCapital
  estado_contable       TEXT,
  estado_pago           TEXT,
  created_at            TIMESTAMPTZ DEFAULT NOW()
);
```

---

### 11. `corredores` — Registro de Corredores
**Origen:** hoja CORREDORES

```sql
CREATE TABLE corredores (
  id                    SERIAL PRIMARY KEY,
  corredor_tax_id       BIGINT,
  nombre                TEXT NOT NULL,
  corredor_type         VARCHAR(10) NOT NULL DEFAULT 'INTERNO'
                          CHECK (corredor_type IN ('INTERNO','EXTERNO')),
  email                 TEXT,
  telefono              TEXT,
  status                VARCHAR(10) DEFAULT 'active',
  created_at            TIMESTAMPTZ DEFAULT NOW()
);
```

**`corredor_type` determina el split de `commission_pricing`:**
- `INTERNO`: 60% → STRUKTURA / 40% → SUCAPITAL
- `EXTERNO`: 50% → STRUKTURA / 50% → SUCAPITAL

Si una operación tiene al menos un corredor `EXTERNO`, se usa el split 50/50. Si todos son `INTERNO` (o no hay corredor), se usa 60/40.

---

### 12. `asignacion_corredores` — Corredores por Operación

```sql
CREATE TABLE asignacion_corredores (
  id                    SERIAL PRIMARY KEY,
  operation_number      INT NOT NULL REFERENCES operations(operation_number),
  corredor_id           INT NOT NULL REFERENCES corredores(id),
  rol                   TEXT,                -- Ej: 'ORIGINADOR', 'CO-CORREDOR'
  created_at            TIMESTAMPTZ DEFAULT NOW()
);
```

**Helper function para determinar split:**
```sql
CREATE OR REPLACE FUNCTION get_commission_split(p_operation INT)
RETURNS TEXT AS $$
  SELECT CASE
    WHEN EXISTS (
      SELECT 1 FROM asignacion_corredores ac
      JOIN corredores c ON ac.corredor_id = c.id
      WHERE ac.operation_number = p_operation
        AND c.corredor_type = 'EXTERNO'
    ) THEN 'EXTERNO'
    ELSE 'INTERNO'
  END;
$$ LANGUAGE sql STABLE;
```

---

## PARTE 2: VIEWS (equivalente a Power Query / fórmulas calculadas)

Estas views reemplazan las hojas calculadas de Excel. Se generan automáticamente con SQL.

---

### VIEW: `tranches_enriched`
**Reemplaza:** hoja "Tranches ENRIQUECIDO"  
**Une:** tranches + operations + counterparties + full_payments + partial_payments

```sql
CREATE VIEW tranches_enriched AS
SELECT
  t.*,
  c.legal_name         AS nombre_comprador,
  c.email_main         AS email,
  c.cell_main          AS telefono,
  op.deal_rate_annual_ea,

  -- Campos calculados de pricing
  COALESCE(t.fv_input, t.pv_input * POWER(1 + op.deal_rate_annual_ea, t.days_pricing::FLOAT/365))
                        AS fv_original,
  CASE
    WHEN t.allocation_basis = 'FV'
    THEN t.fv_input / POWER(1 + t.buyer_rate_dec, t.days_pricing::FLOAT/365)
    ELSE t.pv_input
  END                   AS pv_invertido,
  -- pv_deal_pricing: valor presente a tasa del deal
  COALESCE(t.fv_input, ...) / POWER(1 + op.deal_rate_annual_ea, t.days_pricing::FLOAT/365)
                        AS pv_deal_pricing,
  -- commission = diferencia entre lo que paga el deal y lo que recibe el comprador
  (pv_invertido - pv_deal_pricing) AS commission_pricing,

  -- Estado y saldos actuales
  COALESCE(fp.pv_settled, 0)           AS pv_pagado_total,
  COALESCE(SUM(pp.abono), 0)           AS pv_abonado,
  CASE
    WHEN fp.id IS NOT NULL THEN 'PAGADO TOTAL'
    WHEN SUM(pp.abono) > 0  THEN 'ABONO PARCIAL'
    ELSE 'VIGENTE'
  END                                   AS estado_tranche,
  -- utilidad devengada = acumulado de intereses a hoy
  ...
FROM tranches t
JOIN operations op       ON t.operation_number = op.operation_number
JOIN counterparties c    ON t.buyer_tax_id = c.tax_id
LEFT JOIN full_payments fp ON t.tranche_doc_number = fp.tranche_doc_number
LEFT JOIN partial_payments pp ON t.tranche_doc_number = pp.tranche_doc_number
GROUP BY t.id, c.tax_id, op.operation_number, fp.id;
```

---

### VIEW: `pagos_consolidados`
**Reemplaza:** hoja "pagos consolidados"  
**Unifica:** full_payments + partial_payments + availability_adjustments por comprador

```sql
CREATE VIEW pagos_consolidados AS
  SELECT tranche_doc_number, payment_date, buyer_tax_id, legal_name AS nombre_comprador,
         pv_settled AS pv, payout_to_buyer AS monto_recibido,
         (payout_to_buyer - pv_settled) AS utilidad, 'PAGO TOTAL' AS tipo_pago
  FROM full_payments JOIN tranches USING (tranche_doc_number) JOIN counterparties ON buyer_tax_id = tax_id
UNION ALL
  SELECT tranche_doc_number, payment_date, buyer_tax_id, legal_name,
         pv_abono AS pv, abono AS monto_recibido,
         (abono - pv_abono) AS utilidad, 'ABONO PARCIAL' AS tipo_pago
  FROM partial_payments JOIN tranches USING (tranche_doc_number) JOIN counterparties ON buyer_tax_id = tax_id
UNION ALL
  SELECT tranche_doc_number, payment_date, buyer_tax_id, legal_name,
         0 AS pv, amount AS monto_recibido, amount AS utilidad, concepto AS tipo_pago
  FROM availability_adjustments JOIN counterparties ON buyer_tax_id = tax_id
  WHERE afecta_utilidad = true;
```

---

### VIEW: `disponibilidad_por_comprador`
**Reemplaza:** hoja "DISPONIBIIDAD POR COMRPADOR"  
**Es la view más crítica del sistema**

```sql
CREATE VIEW disponibilidad_por_comprador AS
SELECT
  c.tax_id                          AS buyer_tax_id,
  c.legal_name                      AS nombre_comprador,
  c.email_main                      AS email,
  c.cell_main                       AS telefono,
  COALESCE(pagos.total_pagos, 0)    AS total_pagos,
  COALESCE(pagos.utilidad_pagos, 0) AS utilidad_pagos,
  COALESCE(abonos.total_abonos, 0)  AS total_abonos,
  COALESCE(abonos.utilidad_abonos, 0) AS utilidad_abonos,
  COALESCE(ajustes.total_ajustes, 0)  AS total_ajustes,
  COALESCE(ajustes.utilidad_ajustes, 0) AS utilidad_ajustes,
  (COALESCE(pagos.total_pagos,0) + COALESCE(abonos.total_abonos,0) + COALESCE(ajustes.total_ajustes,0))
                                    AS total_disponible,
  (COALESCE(pagos.utilidad_pagos,0) + COALESCE(abonos.utilidad_abonos,0) + COALESCE(ajustes.utilidad_ajustes,0))
                                    AS utilidad_ejecutada
FROM counterparties c
WHERE c.is_buyer = true
LEFT JOIN (...pagos agregados...) pagos ON c.tax_id = pagos.buyer_tax_id
LEFT JOIN (...abonos agregados...) abonos ON c.tax_id = abonos.buyer_tax_id
LEFT JOIN (...ajustes con afecta_utilidad=true...) ajustes ON c.tax_id = ajustes.buyer_tax_id;
```

---

### VIEW: `vencimientos`
**Reemplaza:** hoja "Vencimientos"

```sql
CREATE VIEW vencimientos AS
SELECT
  t.tranche_doc_number,
  t.buyer_tax_id,
  c.legal_name AS nombre_comprador,
  t.max_payment_date AS fecha_vencimiento,
  t.max_payment_date - CURRENT_DATE AS dias_para_vencimiento,
  te.saldo_fv_actual,
  te.saldo_pv_actual,
  te.estado_tranche
FROM tranches t
JOIN counterparties c ON t.buyer_tax_id = c.tax_id
JOIN tranches_enriched te ON t.tranche_doc_number = te.tranche_doc_number
WHERE te.estado_tranche = 'VIGENTE'
ORDER BY t.max_payment_date ASC;
```

---

## PARTE 3: LÓGICA DE LA MACRO → API ROUTE

La macro VBA `CargarOperacion` se convierte en una **función de servidor** (API Route en Next.js o Server Action). El orden de inserción es **obligatorio**:

```
PASO 1: INSERT INTO operations          (1 fila)
PASO 2: INSERT INTO docs                (N facturas)
PASO 3: INSERT INTO uso_disponibilidad  (solo si origen=REINVERSION)
PASO 4: INSERT INTO tranches            (N tranches)
```

### Input desde la web app (equivalente a hoja "operacion" + "DOCUMENTOS"):

```typescript
interface CargarOperacionPayload {
  // Datos de la operación (hoja "operacion" celdas H3, H5, J1, J2, J4)
  trade_date: string;            // H3
  operation_number: number;      // H5
  seller_tax_id: number;         // J1
  payer_tax_id: number;          // J2
  deal_discount_monthly_pct: number;  // J4
  deal_rate_annual_ea: number;   // I4

  // Documentos (hoja "DOCUMENTOS" filas 8+)
  documentos: {
    doc_number: string;          // Col C
    issue_date: string;          // Col B
    expected_payment_date: string; // Col D
    fv_total: number;            // Col E
    // cobertura = expected_payment_date + 7 días (calculado)
  }[];

  // Tranches (hoja "operacion" filas 8+)
  tranches: {
    doc_number_original: string; // Col B
    tranche_doc_number: string;  // Col F
    buyer_tax_id: number;        // Col H
    buyer_rate_annual_pct: number; // Col L
    fv_input: number;            // Col J
    max_payment_date: string;    // Col O
    origen_inversion: 'NUEVO' | 'REINVERSION'; // Col T (0=REINVERSION, 1=NUEVO en VBA)
  }[];
}
```

### Validación previa (igual que el check de la macro):
- Verificar que `operation_number` no exista ya en `operations`
- Verificar que la suma de `fv_input` por documento coincida con `fv_total` del doc (tolerancia: $1)
- Verificar que el `buyer_tax_id` exista en `counterparties`
- Si `origen_inversion = REINVERSION`: verificar que exista un snapshot ACTIVO

---

## PARTE 4: DIAGRAMA DE RELACIONES

```
counterparties (tax_id PK)
    │
    ├──< operations.seller_tax_id
    ├──< operations.payer_tax_id
    ├──< tranches.buyer_tax_id
    ├──< availability_adjustments.buyer_tax_id
    ├──< snapshots_disponibilidad.buyer_tax_id
    └──< uso_disponibilidad.buyer_tax_id

operations (operation_number PK)
    ├──< docs.operation_number
    ├──< tranches.operation_number
    ├──< full_payments.operation_number
    ├──< partial_payments.operation_number
    └──< uso_disponibilidad.operation_destino

docs (doc_number_original PK)
    └──< tranches.doc_number_original

tranches (tranche_doc_number PK)
    ├──< full_payments.tranche_doc_number
    ├──< partial_payments.tranche_doc_number
    ├──< availability_adjustments.tranche_doc_number
    └──> uso_disponibilidad.uso_id (si REINVERSION)

snapshots_disponibilidad (snapshot_id PK)
    └──< uso_disponibilidad.snapshot_id
```

---

## PARTE 5: NOTAS PARA CLAUDE CODE

1. **Base de datos:** Supabase (PostgreSQL). Usar el cliente `@supabase/supabase-js`.

2. **RLS (Row Level Security):** Configurar por corredor — cada corredor solo ve sus propios compradores asignados (tabla `corredores` + `asignacion_corredores`).

3. **Campos GENERATED vs calculados en app:**
   - `days_pricing` y `buyer_rate_dec` → columnas GENERATED ALWAYS en `tranches` (simples)
   - `pv_buyer_pricing`, `commission_pricing`, `estado_tranche`, saldos → en VIEWS (más complejos)
   - `cobertura` en docs → calcular en la app al insertar (`expected_payment_date + 7`)

4. **Migraciones:** Crear en este orden para respetar FKs:
   `counterparties` → `operations` → `docs` → `snapshots_disponibilidad` → `uso_disponibilidad` → `tranches` → `full_payments` → `partial_payments` → `availability_adjustments`

5. **Función de carga (reemplaza macro VBA):**
   Implementar como Supabase RPC (función PostgreSQL) o como Server Action de Next.js con transacción `BEGIN/COMMIT` para garantizar atomicidad (todo o nada).

6. **Tipos de dato COP:** Usar `NUMERIC(18,2)` para todos los valores monetarios en COP. Nunca `FLOAT`.

7. **Tasa EA:** `deal_rate_annual_ea = POWER(1 + deal_discount_monthly_pct/100, 12) - 1`

8. **Fórmula de PV a FV:**  
   `FV = PV * (1 + rate_annual)^(days/365)`  
   `PV = FV / (1 + rate_annual)^(days/365)`

---

## PARTE 6: CAPA FINANCIERA — Schema `sucapital`

STRUKTURA administra información (trazabilidad, cálculos) pero **no tiene cuentas bancarias**.  
SUCAPITAL tiene dos cuentas:
- **Cuenta compradores** (terceros / contable cuenta 28): recursos de inversionistas
- **Cuenta ingreso propio**: ingresos de SUCAPITAL

El schema `sucapital` registra los movimientos reales de caja que ocurren en las cuentas de SUCAPITAL.

---

### Flujo de caja por operación (Día 0 — al INSERT del tranche):

```
Cuenta compradores SUCAPITAL
    ─ pv_deal_pricing     → Giro al vendedor (GIRO_VENDEDOR)
    ─ commission × split_struktura → Giro a cuenta STRUKTURA (GIRO_COMISION_STRUKTURA)
    ─ commission × split_sucapital → Transferencia a cuenta ingreso SUCAPITAL (GIRO_COMISION_SUCAPITAL)
```

**Split de `commission_pricing`:**
| Tipo corredor operación | STRUKTURA | SUCAPITAL |
|---|---|---|
| Solo corredores INTERNOS (o sin corredor) | 60% | 40% |
| Al menos un corredor EXTERNO | 50% | 50% |

### Flujo de caja al vencimiento / pago:

```
Cuenta compradores SUCAPITAL
    + Recaudo del pagador (RECAUDO_PAGADOR)
    ─ payout_to_buyer     → Retorno al comprador (RETORNO_COMPRADOR)
```

---

### Tabla: `sucapital.subledger_entries`

Libro mayor auxiliar por comprador — cada movimiento que entra o sale de la cuenta compradores.

```sql
CREATE SCHEMA IF NOT EXISTS sucapital;

CREATE TABLE sucapital.subledger_entries (
  id                    BIGSERIAL PRIMARY KEY,
  buyer_tax_id          BIGINT NOT NULL REFERENCES public.counterparties(tax_id),
  operation_number      INT REFERENCES public.operations(operation_number),
  tranche_doc_number    TEXT REFERENCES public.tranches(tranche_doc_number),
  entry_date            DATE NOT NULL,
  entry_type            TEXT NOT NULL CHECK (entry_type IN (
    'INGRESO_COMPRADOR',      -- Comprador deposita capital nuevo
    'GIRO_VENDEDOR',          -- Salida: pago al vendedor de factura (pv_deal_pricing)
    'GIRO_COMISION_STRUKTURA',-- Salida: comisión girada a STRUKTURA
    'GIRO_COMISION_SUCAPITAL',-- Salida: comisión transferida a cuenta propia SUCAPITAL
    'RECAUDO_PAGADOR',        -- Entrada: pago recibido del deudor (pagador)
    'RETORNO_COMPRADOR'       -- Salida: retorno de capital + rendimiento al comprador
  )),
  amount                NUMERIC(18,4) NOT NULL,   -- positivo=entrada, negativo=salida
  balance_after         NUMERIC(18,4) NOT NULL,   -- saldo acumulado del comprador después
  source_ref            TEXT,                     -- Referencia externa (# cheque, transferencia)
  notes                 TEXT,
  created_at            TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX ON sucapital.subledger_entries (buyer_tax_id, entry_date);
CREATE INDEX ON sucapital.subledger_entries (tranche_doc_number);
```

**Invariante de balance por tranche:**
- Día 0: `INGRESO_COMPRADOR = GIRO_VENDEDOR + GIRO_COMISION_STRUKTURA + GIRO_COMISION_SUCAPITAL`
- Vencimiento: `RECAUDO_PAGADOR = RETORNO_COMPRADOR`

---

### Tabla: `sucapital.recaudo_events`

Registro de cada recaudo recibido del pagador, vinculado al full_payment o partial_payment correspondiente.

```sql
CREATE TABLE sucapital.recaudo_events (
  id                        BIGSERIAL PRIMARY KEY,
  operation_number          INT REFERENCES public.operations(operation_number),
  tranche_doc_number        TEXT REFERENCES public.tranches(tranche_doc_number),
  received_date             DATE NOT NULL,
  amount                    NUMERIC(18,4) NOT NULL,
  payer_ref                 TEXT,                    -- # comprobante del pagador
  payment_type              TEXT CHECK (payment_type IN ('FULL','PARTIAL')),
  linked_full_payment_id    INT REFERENCES public.full_payments(id),
  linked_partial_payment_id INT REFERENCES public.partial_payments(id),
  notes                     TEXT,
  created_at                TIMESTAMPTZ DEFAULT NOW()
);
```

---

### Tabla: `sucapital.commission_entries`

Registro de la comisión devengada y girada por tranche, con split explícito.

```sql
CREATE TABLE sucapital.commission_entries (
  id                        BIGSERIAL PRIMARY KEY,
  tranche_doc_number        TEXT NOT NULL REFERENCES public.tranches(tranche_doc_number),
  recognition_date          DATE NOT NULL,           -- Fecha del giro (Día 0 del tranche)
  commission_pricing_total  NUMERIC(18,4) NOT NULL,  -- = pv_buyer_pricing - pv_deal_pricing
  corredor_split_type       TEXT NOT NULL CHECK (corredor_split_type IN ('INTERNO','EXTERNO')),
  split_pct_struktura       NUMERIC(5,4) NOT NULL,   -- 0.6000 o 0.5000
  split_pct_sucapital       NUMERIC(5,4) NOT NULL,   -- 0.4000 o 0.5000
  commission_struktura      NUMERIC(18,4) NOT NULL,
  commission_sucapital      NUMERIC(18,4) NOT NULL,
  notes                     TEXT,
  created_at                TIMESTAMPTZ DEFAULT NOW(),

  CONSTRAINT commission_split_check CHECK (
    ABS((commission_struktura + commission_sucapital) - commission_pricing_total) < 1.0
  )
);
```

---

### TypeScript — lógica de split al hacer INSERT de tranche:

```typescript
// Al insertar un tranche, determinar split de comisión
async function getCommissionSplit(operationNumber: number): Promise<'INTERNO' | 'EXTERNO'> {
  const { data } = await supabase
    .from('asignacion_corredores')
    .select('corredores(corredor_type)')
    .eq('operation_number', operationNumber)
  
  const hasExternal = data?.some(
    (row: any) => row.corredores?.corredor_type === 'EXTERNO'
  )
  return hasExternal ? 'EXTERNO' : 'INTERNO'
}

// Calcular montos
const splitType        = await getCommissionSplit(operation_number)
const pct_struktura    = splitType === 'EXTERNO' ? 0.50 : 0.60
const pct_sucapital    = splitType === 'EXTERNO' ? 0.50 : 0.40
const comm_struktura   = commission_pricing * pct_struktura
const comm_sucapital   = commission_pricing * pct_sucapital

// Ejemplo numérico (BE-7586):
// commission_pricing = 149,945.01
// INTERNO → STRUKTURA = 89,967.01 | SUCAPITAL = 59,978.00
// EXTERNO → STRUKTURA = 74,972.50 | SUCAPITAL = 74,972.50
```

---

### Orden de INSERT incluyendo capa financiera:

```
PASO 1: INSERT INTO public.operations
PASO 2: INSERT INTO public.docs
PASO 3: INSERT INTO public.uso_disponibilidad  (solo si REINVERSION)
PASO 4: INSERT INTO public.tranches
         └─ calcular commission_pricing, split_type, montos
PASO 5: INSERT INTO sucapital.commission_entries   (1 fila por tranche)
PASO 6: INSERT INTO sucapital.subledger_entries    (3 filas por tranche):
         - GIRO_VENDEDOR         amount = -pv_deal_pricing
         - GIRO_COMISION_STRUKTURA amount = -comm_struktura
         - GIRO_COMISION_SUCAPITAL amount = -comm_sucapital
         (INGRESO_COMPRADOR se registra cuando el comprador deposita, puede ser antes)
```
