-- =============================================================================
-- MIGRACIÓN 001 — Schema público (datos operacionales)
-- Sistema: SuCapital / Struktura — Factoring
-- Fecha: 2026-04-22
-- Ejecutar en Supabase SQL Editor (o via CLI: supabase db push)
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1. counterparties — Maestro de terceros (compradores, vendedores, pagadores)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.counterparties (
  tax_id        BIGINT PRIMARY KEY,
  dv            SMALLINT,
  person_type   VARCHAR(2) CHECK (person_type IN ('PN','PJ')),
  legal_name    TEXT NOT NULL,
  email_main    TEXT,
  cell_main     TEXT,
  is_buyer      BOOLEAN DEFAULT false,
  is_seller     BOOLEAN DEFAULT false,
  is_payer      BOOLEAN DEFAULT false,
  status        VARCHAR(10) DEFAULT 'active' CHECK (status IN ('active','inactive')),
  created_at    TIMESTAMPTZ DEFAULT NOW()
);

-- ---------------------------------------------------------------------------
-- 2. corredores — Intermediarios (INTERNO = solo entre SuCapital/Struktura)
--                                (EXTERNO = corredor de tercero)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.corredores (
  id              SERIAL PRIMARY KEY,
  corredor_tax_id BIGINT REFERENCES public.counterparties(tax_id),
  nombre          TEXT NOT NULL,
  corredor_type   VARCHAR(10) NOT NULL DEFAULT 'INTERNO'
                    CHECK (corredor_type IN ('INTERNO','EXTERNO')),
  email           TEXT,
  telefono        TEXT,
  status          VARCHAR(10) DEFAULT 'active',
  created_at      TIMESTAMPTZ DEFAULT NOW()
);

-- ---------------------------------------------------------------------------
-- 3. operations — Compras de cartera
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.operations (
  operation_number          SERIAL PRIMARY KEY,
  trade_date                DATE NOT NULL,
  seller_tax_id             BIGINT REFERENCES public.counterparties(tax_id),
  payer_tax_id              BIGINT REFERENCES public.counterparties(tax_id),
  deal_discount_monthly_pct NUMERIC(6,4) NOT NULL,
  deal_rate_annual_ea       NUMERIC(10,8) NOT NULL,
  -- deal_rate_annual_ea = POWER(1 + deal_discount_monthly_pct/100, 12) - 1
  day_count_basis           SMALLINT DEFAULT 365,
  currency                  VARCHAR(3) DEFAULT 'COP',
  status                    VARCHAR(10) DEFAULT 'active'
                              CHECK (status IN ('draft','active','closed')),
  notes                     TEXT,
  created_at                TIMESTAMPTZ DEFAULT NOW()
);

-- ---------------------------------------------------------------------------
-- 4. asignacion_corredores — Corredores por operación
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.asignacion_corredores (
  id               SERIAL PRIMARY KEY,
  operation_number INT NOT NULL REFERENCES public.operations(operation_number),
  corredor_id      INT NOT NULL REFERENCES public.corredores(id),
  rol              TEXT,
  created_at       TIMESTAMPTZ DEFAULT NOW()
);

-- ---------------------------------------------------------------------------
-- 5. docs — Facturas / documentos por operación
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.docs (
  id                    SERIAL PRIMARY KEY,
  operation_number      INT NOT NULL REFERENCES public.operations(operation_number),
  doc_type              VARCHAR(20) DEFAULT 'factura'
                          CHECK (doc_type IN ('factura','pagare','cheque','contrato','otro')),
  doc_number_original   TEXT NOT NULL UNIQUE,
  issue_date            DATE,
  expected_payment_date DATE,
  cobertura             DATE,  -- = expected_payment_date + 7 días (calcular en app)
  fv_total              NUMERIC(18,2) NOT NULL,
  created_at            TIMESTAMPTZ DEFAULT NOW()
);

-- ---------------------------------------------------------------------------
-- 6. snapshots_disponibilidad — Cortes de disponibilidad por comprador
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.snapshots_disponibilidad (
  snapshot_id           TEXT PRIMARY KEY,
  fecha_corte           DATE NOT NULL,
  buyer_tax_id          BIGINT NOT NULL REFERENCES public.counterparties(tax_id),
  snapshot_anterior     TEXT REFERENCES public.snapshots_disponibilidad(snapshot_id),
  saldo_snp_anterior    NUMERIC(18,2) DEFAULT 0,
  pagos_periodo         NUMERIC(18,2) DEFAULT 0,
  abonos_periodo        NUMERIC(18,2) DEFAULT 0,
  ajustes_periodo       NUMERIC(18,2) DEFAULT 0,
  usos_snp_anterior     NUMERIC(18,2) DEFAULT 0,
  total_disponible      NUMERIC(18,2),
  total_usado_este_snp  NUMERIC(18,2) DEFAULT 0,
  estado                VARCHAR(10) DEFAULT 'ACTIVO' CHECK (estado IN ('ACTIVO','CERRADO')),
  fecha_cierre          DATE,
  notas                 TEXT,
  created_at            TIMESTAMPTZ DEFAULT NOW()
);

-- ---------------------------------------------------------------------------
-- 7. uso_disponibilidad — Registro de reinversiones
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.uso_disponibilidad (
  uso_id            TEXT PRIMARY KEY,
  fecha_uso         DATE NOT NULL,
  snapshot_id       TEXT NOT NULL REFERENCES public.snapshots_disponibilidad(snapshot_id),
  buyer_tax_id      BIGINT NOT NULL REFERENCES public.counterparties(tax_id),
  tranche_destino   TEXT,   -- tranche_doc_number destino (FK deferrable, se completa post-INSERT tranche)
  operation_destino INT REFERENCES public.operations(operation_number),
  monto_usado_pv    NUMERIC(18,2) NOT NULL,
  tipo_uso          TEXT DEFAULT 'REINVERSION',
  gmf               NUMERIC(18,2),
  notas             TEXT,
  created_at        TIMESTAMPTZ DEFAULT NOW()
);

-- ---------------------------------------------------------------------------
-- 8. tranches — Tramos de inversión por comprador (tabla central del sistema)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.tranches (
  id                    SERIAL PRIMARY KEY,
  operation_number      INT NOT NULL REFERENCES public.operations(operation_number),
  doc_number_original   TEXT NOT NULL REFERENCES public.docs(doc_number_original),
  row_seq               INT,
  split_count           INT DEFAULT 1,
  tranche_index         INT DEFAULT 1,
  tranche_doc_number    TEXT NOT NULL UNIQUE,   -- Ej: BE-7539, BE-7540/01
  buyer_tax_id          BIGINT NOT NULL REFERENCES public.counterparties(tax_id),
  buyer_rate_annual_pct NUMERIC(6,2) NOT NULL,
  allocation_basis      VARCHAR(2) DEFAULT 'FV' CHECK (allocation_basis IN ('PV','FV')),
  pv_input              NUMERIC(18,2),
  fv_input              NUMERIC(18,2),
  trade_date            DATE NOT NULL,
  max_payment_date      DATE NOT NULL,
  origen_inversion      VARCHAR(20) DEFAULT 'NUEVO'
                          CHECK (origen_inversion IN ('NUEVO','REINVERSION')),
  uso_id_ref            TEXT REFERENCES public.uso_disponibilidad(uso_id),
  notes                 TEXT,
  created_at            TIMESTAMPTZ DEFAULT NOW(),

  -- Columnas GENERATED (calculadas automáticamente por PostgreSQL)
  days_pricing          INT GENERATED ALWAYS AS (max_payment_date - trade_date) STORED,
  buyer_rate_dec        NUMERIC(10,8) GENERATED ALWAYS AS (buyer_rate_annual_pct / 100.0) STORED,

  -- Columnas calculadas al INSERT por el Server Action (congeladas en el día de la operación)
  -- Razón: buyer_rate y deal_rate se negocian por operación; el resultado NO debe recalcularse
  -- si las tasas cambian en operaciones futuras. Verificadas al centavo contra Excel.
  -- Fórmulas canónicas en: docs/FORMULAS_TRANCHES_SUPABASE.md
  fv_portion            NUMERIC(18,4),   -- fv_input (si FV) | pv_input*(1+deal_r)^(days/365) (si PV)
  pv_buyer_pricing      NUMERIC(18,4),   -- fv_portion / (1 + buyer_rate_dec)^(days_pricing/365)
  pv_deal_pricing       NUMERIC(18,4),   -- fv_portion / (1 + deal_rate_annual_ea)^(days_pricing/365)
  commission_pricing    NUMERIC(18,4)    -- pv_buyer_pricing - pv_deal_pricing
);

CREATE INDEX IF NOT EXISTS tranches_buyer_idx ON public.tranches(buyer_tax_id);
CREATE INDEX IF NOT EXISTS tranches_operation_idx ON public.tranches(operation_number);

-- ---------------------------------------------------------------------------
-- 9. full_payments — Pagos totales
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.full_payments (
  id                    SERIAL PRIMARY KEY,
  operation_number      INT NOT NULL REFERENCES public.operations(operation_number),
  tranche_doc_number    TEXT NOT NULL UNIQUE REFERENCES public.tranches(tranche_doc_number),
  payment_date          DATE NOT NULL,
  fecha_cobertura       DATE,
  pv_settled            NUMERIC(18,2) NOT NULL,
  days_from_trade       INT,
  payout_to_buyer       NUMERIC(18,2),
  saldo_cobertura       NUMERIC(18,2),
  notes                 TEXT,
  created_at            TIMESTAMPTZ DEFAULT NOW()
  -- UNIQUE en tranche_doc_number: solo un pago total por tranche
);

-- ---------------------------------------------------------------------------
-- 10. partial_payments — Abonos parciales (encadenados)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.partial_payments (
  id                    SERIAL PRIMARY KEY,
  operation_number      INT NOT NULL REFERENCES public.operations(operation_number),
  tranche_doc_number    TEXT NOT NULL REFERENCES public.tranches(tranche_doc_number),
  seq                   INT NOT NULL DEFAULT 1,  -- Secuencia del abono (1, 2, 3...)
  payment_date          DATE NOT NULL,
  abono                 NUMERIC(18,2) NOT NULL,  -- Monto recibido del pagador (cash)
  -- CAMPOS CALCULADOS (se insertan al guardar, o en VIEW):
  days_from_trade       INT,         -- payment_date - trade_date
  pv_abono              NUMERIC(18,2), -- abono / (1+r)^(days_from_trade/365)
  fv_abono              NUMERIC(18,2), -- pv_abono * (1+r)^(days_pricing/365)
  saldo_ini_fv          NUMERIC(18,2), -- fv_portion (abono 1) o saldo_fv abono anterior
  saldo_ini_pv          NUMERIC(18,2), -- pv_buyer_pricing (abono 1) o saldo_pv anterior
  saldo_fv              NUMERIC(18,2), -- saldo_ini_fv - fv_abono
  saldo_pv              NUMERIC(18,2), -- saldo_ini_pv - pv_abono
  remate                BOOLEAN DEFAULT false,   -- true si ABS(saldo_pv) < 500
  notes                 TEXT,
  created_at            TIMESTAMPTZ DEFAULT NOW(),

  CONSTRAINT partial_payments_seq_unique UNIQUE (tranche_doc_number, seq),
  -- Un tranche no puede estar en full_payments Y partial_payments
  CONSTRAINT no_full_and_partial CHECK (
    NOT EXISTS (
      SELECT 1 FROM public.full_payments fp
      WHERE fp.tranche_doc_number = tranche_doc_number
    )
  )
);

CREATE INDEX IF NOT EXISTS partial_payments_tranche_idx
  ON public.partial_payments(tranche_doc_number, seq);

-- ---------------------------------------------------------------------------
-- 11. availability_adjustments — Ajustes de disponibilidad (GMF, giros directos)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.availability_adjustments (
  id                    SERIAL PRIMARY KEY,
  operation_number      INT REFERENCES public.operations(operation_number),
  tranche_doc_number    TEXT REFERENCES public.tranches(tranche_doc_number),
  payment_date          DATE NOT NULL,
  buyer_tax_id          BIGINT NOT NULL REFERENCES public.counterparties(tax_id),
  amount                NUMERIC(18,2) NOT NULL,
  concepto              TEXT NOT NULL,
  tipo_ajuste           VARCHAR(20) CHECK (tipo_ajuste IN ('UTILIDAD','CAPITAL')),
  afecta_utilidad       BOOLEAN DEFAULT true,   -- GMF=true, GIRO DIRECTO=false
  notes                 TEXT,
  created_at            TIMESTAMPTZ DEFAULT NOW()
);

-- ---------------------------------------------------------------------------
-- 12. snapshot_comisiones — Control de comisiones por período
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.snapshot_comisiones (
  id                    SERIAL PRIMARY KEY,
  snapshot_id           TEXT REFERENCES public.snapshots_disponibilidad(snapshot_id),
  periodo               TEXT,
  comision_total        NUMERIC(18,2),
  struktura_pct         NUMERIC(18,2),
  sucapital_pct         NUMERIC(18,2),
  estado_contable       TEXT,
  estado_pago           TEXT,
  created_at            TIMESTAMPTZ DEFAULT NOW()
);

-- ---------------------------------------------------------------------------
-- FUNCIÓN HELPER — Determinar tipo de split por operación
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_commission_split_type(p_operation INT)
RETURNS TEXT AS $$
  SELECT CASE
    WHEN EXISTS (
      SELECT 1
      FROM public.asignacion_corredores ac
      JOIN public.corredores c ON ac.corredor_id = c.id
      WHERE ac.operation_number = p_operation
        AND c.corredor_type = 'EXTERNO'
    ) THEN 'EXTERNO'
    ELSE 'INTERNO'
  END;
$$ LANGUAGE sql STABLE;
