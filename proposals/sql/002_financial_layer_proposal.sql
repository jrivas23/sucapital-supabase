-- =============================================================================
-- MIGRACIÓN 002 — Capa financiera (schema sucapital)
-- Sistema: SuCapital — Movimientos de caja y comisiones
-- Fecha: 2026-04-22
--
-- MODELO:
--   STRUKTURA: solo información / trazabilidad — NO tiene cuentas bancarias
--   SUCAPITAL: tiene todas las cuentas bancarias
--     • Cuenta compradores (terceros / contable cuenta 28)
--     • Cuenta ingreso propio
--
-- SPLIT commission_pricing:
--   Solo corredores INTERNOS  →  60% STRUKTURA  /  40% SUCAPITAL
--   Al menos un EXTERNO       →  50% STRUKTURA  /  50% SUCAPITAL
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS sucapital;

-- ---------------------------------------------------------------------------
-- 1. subledger_entries — Libro mayor auxiliar por comprador
--    Registra todos los movimientos de la cuenta compradores de SUCAPITAL
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS sucapital.subledger_entries (
  id                  BIGSERIAL PRIMARY KEY,
  buyer_tax_id        BIGINT NOT NULL REFERENCES public.counterparties(tax_id),
  operation_number    INT REFERENCES public.operations(operation_number),
  tranche_doc_number  TEXT REFERENCES public.tranches(tranche_doc_number),
  entry_date          DATE NOT NULL,
  entry_type          TEXT NOT NULL CHECK (entry_type IN (
    'INGRESO_COMPRADOR',       -- Comprador deposita capital (nuevo o reinversión)
    'GIRO_VENDEDOR',           -- Salida: pago al vendedor = pv_deal_pricing
    'GIRO_COMISION_STRUKTURA', -- Salida: comisión girada a STRUKTURA
    'GIRO_COMISION_SUCAPITAL', -- Salida: comisión a cuenta propia SUCAPITAL
    'RECAUDO_PAGADOR',         -- Entrada: pago recibido del deudor
    'RETORNO_COMPRADOR'        -- Salida: capital + rendimiento al comprador = payout_to_buyer
  )),
  amount              NUMERIC(18,4) NOT NULL,   -- positivo = entrada, negativo = salida
  balance_after       NUMERIC(18,4) NOT NULL,   -- saldo acumulado del comprador después
  source_ref          TEXT,                     -- # comprobante / referencia externa
  notes               TEXT,
  created_at          TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS subledger_buyer_date_idx
  ON sucapital.subledger_entries (buyer_tax_id, entry_date);
CREATE INDEX IF NOT EXISTS subledger_tranche_idx
  ON sucapital.subledger_entries (tranche_doc_number);

-- Invariante de balance por tranche (documentada, no enforcement por FK):
-- Día 0:
--   |INGRESO_COMPRADOR| = |GIRO_VENDEDOR| + |GIRO_COMISION_STRUKTURA| + |GIRO_COMISION_SUCAPITAL|
-- Vencimiento:
--   |RECAUDO_PAGADOR| = |RETORNO_COMPRADOR|

-- ---------------------------------------------------------------------------
-- 2. recaudo_events — Recaudos recibidos del pagador
--    Vincula cada recaudo con su full_payment o partial_payment
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS sucapital.recaudo_events (
  id                          BIGSERIAL PRIMARY KEY,
  operation_number            INT REFERENCES public.operations(operation_number),
  tranche_doc_number          TEXT REFERENCES public.tranches(tranche_doc_number),
  received_date               DATE NOT NULL,
  amount                      NUMERIC(18,4) NOT NULL,
  payer_ref                   TEXT,        -- # comprobante del pagador
  payment_type                TEXT CHECK (payment_type IN ('FULL','PARTIAL')),
  linked_full_payment_id      INT REFERENCES public.full_payments(id),
  linked_partial_payment_id   INT REFERENCES public.partial_payments(id),
  notes                       TEXT,
  created_at                  TIMESTAMPTZ DEFAULT NOW(),

  -- Solo uno de los dos links puede estar poblado
  CONSTRAINT one_payment_link CHECK (
    (linked_full_payment_id IS NULL) OR (linked_partial_payment_id IS NULL)
  )
);

CREATE INDEX IF NOT EXISTS recaudo_tranche_idx
  ON sucapital.recaudo_events (tranche_doc_number);

-- ---------------------------------------------------------------------------
-- 3. commission_entries — Comisiones devengadas y giradas por tranche
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS sucapital.commission_entries (
  id                        BIGSERIAL PRIMARY KEY,
  tranche_doc_number        TEXT NOT NULL REFERENCES public.tranches(tranche_doc_number),
  recognition_date          DATE NOT NULL,            -- Día 0 del tranche

  -- Totales
  commission_pricing_total  NUMERIC(18,4) NOT NULL,   -- = pv_buyer_pricing - pv_deal_pricing

  -- Split
  corredor_split_type       TEXT NOT NULL
                              CHECK (corredor_split_type IN ('INTERNO','EXTERNO')),
  split_pct_struktura       NUMERIC(5,4) NOT NULL,    -- 0.6000 o 0.5000
  split_pct_sucapital       NUMERIC(5,4) NOT NULL,    -- 0.4000 o 0.5000

  -- Montos girados
  commission_struktura      NUMERIC(18,4) NOT NULL,   -- commission_pricing × split_pct_struktura
  commission_sucapital      NUMERIC(18,4) NOT NULL,   -- commission_pricing × split_pct_sucapital

  notes                     TEXT,
  created_at                TIMESTAMPTZ DEFAULT NOW(),

  CONSTRAINT commission_split_check CHECK (
    ABS((commission_struktura + commission_sucapital) - commission_pricing_total) < 1.0
  ),
  CONSTRAINT split_pcts_sum CHECK (
    ABS((split_pct_struktura + split_pct_sucapital) - 1.0) < 0.0001
  ),
  CONSTRAINT one_entry_per_tranche UNIQUE (tranche_doc_number)
);

-- ---------------------------------------------------------------------------
-- VIEW: sucapital.balance_por_comprador
--   Saldo actual de cada comprador en cuenta compradores SUCAPITAL
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW sucapital.balance_por_comprador AS
SELECT
  s.buyer_tax_id,
  c.legal_name            AS nombre_comprador,
  SUM(s.amount)           AS balance_total,
  MAX(s.entry_date)       AS ultimo_movimiento,
  COUNT(*)                AS num_movimientos
FROM sucapital.subledger_entries s
JOIN public.counterparties c ON s.buyer_tax_id = c.tax_id
GROUP BY s.buyer_tax_id, c.legal_name;

-- ---------------------------------------------------------------------------
-- VIEW: sucapital.comisiones_por_periodo
--   Resumen de comisiones STRUKTURA / SUCAPITAL por mes
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW sucapital.comisiones_por_periodo AS
SELECT
  TO_CHAR(recognition_date, 'YYYY-MM')       AS periodo,
  SUM(commission_pricing_total)               AS comision_total,
  SUM(commission_struktura)                   AS total_struktura,
  SUM(commission_sucapital)                   AS total_sucapital,
  COUNT(*)                                    AS num_tranches,
  SUM(CASE WHEN corredor_split_type = 'EXTERNO' THEN 1 ELSE 0 END) AS tranches_con_corredor_externo
FROM sucapital.commission_entries
GROUP BY TO_CHAR(recognition_date, 'YYYY-MM')
ORDER BY periodo DESC;

-- ---------------------------------------------------------------------------
-- EJEMPLO NUMÉRICO (BE-7586 — verificado):
--   commission_pricing = 149,945.01
--
--   INTERNO split:
--     commission_struktura = 149,945.01 × 0.60 = 89,967.01
--     commission_sucapital = 149,945.01 × 0.40 = 59,978.00
--
--   EXTERNO split:
--     commission_struktura = 149,945.01 × 0.50 = 74,972.50
--     commission_sucapital = 149,945.01 × 0.50 = 74,972.51
-- ---------------------------------------------------------------------------
