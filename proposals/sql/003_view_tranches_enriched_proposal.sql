-- =============================================================================
-- VIEW: tranches_enriched
-- Propuesta: proposals/sql/003_view_tranches_enriched_proposal.sql
-- Fecha: 2026-04-28
-- Reemplaza: hoja "Tranches ENRIQUECIDO" de Power Query en Excel
-- Depende de: 001_public_schema_proposal.sql (tranches con fv_portion, pv_buyer_pricing,
--             pv_deal_pricing, commission_pricing almacenados al INSERT)
-- Autoridad de fórmulas: docs/FORMULAS_TRANCHES_SUPABASE.md
-- =============================================================================
--
-- COLUMNAS DINÁMICAS (se recalculan en tiempo real — cambian cada día):
--   valor_actual        → FV del capital invertido a hoy
--   utilidad_devengada  → ganancia acumulada a hoy
--   saldo_pv_actual     → capital pendiente de cobrar
--   saldo_fv_actual     → FV pendiente de cobrar
--   estado_tranche      → VIGENTE | ABONO PARCIAL | CERRADO
--   dias_al_vencimiento → días restantes hasta max_payment_date
--
-- COLUMNAS ESTÁTICAS (leídas directamente de tranches — congeladas al INSERT):
--   fv_portion, pv_buyer_pricing, pv_deal_pricing, commission_pricing
--   buyer_rate_dec, days_pricing, trade_date, max_payment_date, etc.
--
-- REGLA DE NEGOCIO — tranche CERRADO cuando:
--   (a) existe registro en full_payments, O
--   (b) ABS(saldo_pv_actual) < 500  (tolerancia $500 para remates)
-- =============================================================================

CREATE OR REPLACE VIEW public.tranches_enriched AS

WITH

-- -----------------------------------------------------------------------
-- CTE 1: último abono parcial por tranche
-- Necesario para saldo_fv_actual y saldo_pv_actual.
-- NO es una suma — es el saldo encadenado del último abono de la cadena.
-- -----------------------------------------------------------------------
ultimo_abono AS (
  SELECT DISTINCT ON (tranche_doc_number)
    tranche_doc_number,
    saldo_fv   AS ultimo_saldo_fv,
    saldo_pv   AS ultimo_saldo_pv,
    seq        AS ultimo_seq
  FROM public.partial_payments
  ORDER BY tranche_doc_number, seq DESC
),

-- -----------------------------------------------------------------------
-- CTE 2: suma de abonos (efectivo) por tranche — para reportes
-- -----------------------------------------------------------------------
resumen_abonos AS (
  SELECT
    tranche_doc_number,
    COUNT(*)          AS num_abonos,
    SUM(abono)        AS total_abonado_cash,
    SUM(pv_abono)     AS total_pv_abonado,
    SUM(fv_abono)     AS total_fv_abonado
  FROM public.partial_payments
  GROUP BY tranche_doc_number
)

SELECT
  -- -----------------------------------------------------------------------
  -- IDENTIFICACIÓN Y ESTRUCTURA
  -- -----------------------------------------------------------------------
  t.id,
  t.tranche_doc_number,
  t.operation_number,
  t.doc_number_original,
  t.row_seq,
  t.split_count,
  t.tranche_index,

  -- -----------------------------------------------------------------------
  -- COMPRADOR
  -- -----------------------------------------------------------------------
  t.buyer_tax_id,
  c.legal_name          AS nombre_comprador,
  c.email_main          AS email_comprador,
  c.cell_main           AS telefono_comprador,

  -- -----------------------------------------------------------------------
  -- TASAS (congeladas al INSERT)
  -- buyer_rate_annual_pct: tasa del comprador en % anual EA
  -- buyer_rate_dec: tasa del comprador en decimal EA (GENERATED)
  -- deal_rate_annual_ea: tasa del deal en decimal EA (de operations)
  -- -----------------------------------------------------------------------
  t.buyer_rate_annual_pct,
  t.buyer_rate_dec,
  op.deal_rate_annual_ea,

  -- -----------------------------------------------------------------------
  -- INPUTS ORIGINALES
  -- -----------------------------------------------------------------------
  t.allocation_basis,
  t.fv_input,
  t.pv_input,
  t.trade_date,
  t.max_payment_date,
  t.days_pricing,
  t.origen_inversion,
  t.uso_id_ref,

  -- -----------------------------------------------------------------------
  -- PRICING (congelado al INSERT — negociado ese día, no recalcular)
  -- Fórmulas en: docs/FORMULAS_TRANCHES_SUPABASE.md
  -- -----------------------------------------------------------------------
  t.fv_portion,                      -- Capital a recibir al vencimiento
  t.pv_buyer_pricing,                -- Lo que invirtió el comprador (capital)
  t.pv_deal_pricing,                 -- Lo que se pagó al vendedor
  t.commission_pricing,              -- Margen bruto de la operación

  -- -----------------------------------------------------------------------
  -- VALOR ACTUAL Y UTILIDAD DEVENGADA (dinámico — cambia cada día)
  -- valor_actual = cuánto valdría hoy si el pagador pagara ahora
  -- utilidad_devengada = lo que ha ganado el comprador hasta hoy
  -- Fórmula: FV = PV * (1+r)^(t/365)  — interés compuesto siempre
  -- -----------------------------------------------------------------------
  ROUND(
    t.pv_buyer_pricing
    * POWER(1.0 + t.buyer_rate_dec,
            (CURRENT_DATE - t.trade_date)::FLOAT / 365.0),
    4
  )                                  AS valor_actual,

  ROUND(
    t.pv_buyer_pricing
    * POWER(1.0 + t.buyer_rate_dec,
            (CURRENT_DATE - t.trade_date)::FLOAT / 365.0)
    - t.pv_buyer_pricing,
    4
  )                                  AS utilidad_devengada,

  -- -----------------------------------------------------------------------
  -- SALDOS ACTUALES (dinámico — depende de pagos registrados)
  --
  -- Lógica:
  --   Si hay full_payment  → saldo = 0
  --   Si hay partial_payments → saldo = último saldo_fv / saldo_pv de la cadena
  --   Si no hay ningún pago → saldo = fv_portion / pv_buyer_pricing original
  -- -----------------------------------------------------------------------
  CASE
    WHEN fp.tranche_doc_number IS NOT NULL THEN 0
    ELSE COALESCE(ua.ultimo_saldo_fv, t.fv_portion)
  END                                AS saldo_fv_actual,

  CASE
    WHEN fp.tranche_doc_number IS NOT NULL THEN 0
    ELSE COALESCE(ua.ultimo_saldo_pv, t.pv_buyer_pricing)
  END                                AS saldo_pv_actual,

  -- -----------------------------------------------------------------------
  -- ESTADO DEL TRANCHE
  -- CERRADO: tiene full_payment O saldo_pv < $500 (remate completado)
  -- ABONO PARCIAL: tiene al menos un abono pero no está cerrado
  -- VIGENTE: sin pagos aún
  -- -----------------------------------------------------------------------
  CASE
    WHEN fp.tranche_doc_number IS NOT NULL
      THEN 'CERRADO'
    WHEN ABS(COALESCE(ua.ultimo_saldo_pv, t.pv_buyer_pricing)) < 500
      THEN 'CERRADO'
    WHEN ra.num_abonos IS NOT NULL AND ra.num_abonos > 0
      THEN 'ABONO PARCIAL'
    ELSE 'VIGENTE'
  END                                AS estado_tranche,

  -- -----------------------------------------------------------------------
  -- DÍAS AL VENCIMIENTO (negativo = vencido)
  -- -----------------------------------------------------------------------
  (t.max_payment_date - CURRENT_DATE) AS dias_al_vencimiento,

  -- -----------------------------------------------------------------------
  -- RESUMEN DE ABONOS PARCIALES
  -- -----------------------------------------------------------------------
  COALESCE(ra.num_abonos, 0)         AS num_abonos,
  COALESCE(ra.total_abonado_cash, 0) AS total_abonado_cash,
  COALESCE(ra.total_pv_abonado, 0)   AS total_pv_abonado,
  COALESCE(ra.total_fv_abonado, 0)   AS total_fv_abonado,

  -- -----------------------------------------------------------------------
  -- DATOS DE PAGO TOTAL (si existe)
  -- -----------------------------------------------------------------------
  fp.payment_date                    AS fecha_pago_total,
  fp.payout_to_buyer                 AS monto_pagado_total,
  fp.saldo_cobertura                 AS saldo_cobertura_pago,  -- MAX(0, payout*(1+r)^(dias/365)-payout)

  -- -----------------------------------------------------------------------
  -- METADATA
  -- -----------------------------------------------------------------------
  t.notes,
  t.created_at

FROM public.tranches t

-- Comprador
JOIN public.counterparties c
  ON t.buyer_tax_id = c.tax_id

-- Operación (para deal_rate_annual_ea)
JOIN public.operations op
  ON t.operation_number = op.operation_number

-- Pago total (opcional)
LEFT JOIN public.full_payments fp
  ON t.tranche_doc_number = fp.tranche_doc_number

-- Último abono de la cadena (opcional)
LEFT JOIN ultimo_abono ua
  ON t.tranche_doc_number = ua.tranche_doc_number

-- Resumen de abonos (opcional)
LEFT JOIN resumen_abonos ra
  ON t.tranche_doc_number = ra.tranche_doc_number;

-- =============================================================================
-- COMENTARIO: ¿POR QUÉ NO SE USA GROUP BY?
-- No hay agregaciones directas sobre tranches — las CTEs ya pre-agregan
-- partial_payments. Esto evita el problema de GROUP BY con t.* y mantiene
-- la VIEW legible y eficiente.
-- =============================================================================


-- =============================================================================
-- VIEW DEPENDIENTE: vencimientos
-- Usa tranches_enriched — solo tranches VIGENTES o ABONO PARCIAL
-- ordenados por fecha de vencimiento más próxima
-- =============================================================================
CREATE OR REPLACE VIEW public.vencimientos AS
SELECT
  te.tranche_doc_number,
  te.operation_number,
  te.buyer_tax_id,
  te.nombre_comprador,
  te.max_payment_date         AS fecha_vencimiento,
  te.dias_al_vencimiento,
  te.fv_portion,
  te.pv_buyer_pricing,
  te.saldo_fv_actual,
  te.saldo_pv_actual,
  te.valor_actual,
  te.utilidad_devengada,
  te.estado_tranche,
  te.num_abonos
FROM public.tranches_enriched te
WHERE te.estado_tranche IN ('VIGENTE', 'ABONO PARCIAL')
ORDER BY te.max_payment_date ASC;


-- =============================================================================
-- ÍNDICE DE SOPORTE para la CTE ultimo_abono (si no existe ya)
-- partial_payments ya tiene: UNIQUE (tranche_doc_number, seq)
-- Este índice cubre el ORDER BY seq DESC del DISTINCT ON
-- =============================================================================
CREATE INDEX IF NOT EXISTS partial_payments_tranche_seq_desc_idx
  ON public.partial_payments (tranche_doc_number, seq DESC);
