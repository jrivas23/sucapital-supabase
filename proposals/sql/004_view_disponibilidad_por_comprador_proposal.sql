-- =============================================================================
-- VIEW: disponibilidad_por_comprador
-- Propuesta: proposals/sql/004_view_disponibilidad_por_comprador_proposal.sql
-- Fecha: 2026-04-28  |  Modelo: B — disponibilidad dinámica (decisión directiva)
-- Reemplaza: hoja "CONTROL_DISPONIBILIDAD" + "DISP_REINVERSION" de Power Query
-- Depende de: 001_public_schema_proposal.sql
-- =============================================================================
--
-- ARQUITECTURA — MODELO B (DINÁMICO)
--
--   El snapshot es un punto de partida congelado al corte, no el saldo operativo.
--   La disponibilidad real de hoy incorpora TODOS los movimientos posteriores
--   al fecha_corte del snapshot activo, sin esperar al próximo snapshot.
--
--   FÓRMULA CENTRAL:
--
--     saldo_disponible_hoy =
--         snapshots_disponibilidad.total_disponible        ← congelado al corte
--       + SUM(full_payments.payout_to_buyer)               ← pagos post-corte
--       + SUM(partial_payments.abono)                      ← abonos post-corte (cash)
--       + SUM(availability_adjustments.amount)             ← ajustes post-corte con signo
--       - SUM(uso_disponibilidad.monto_usado_pv + gmf)     ← usos vinculados al snp activo
--
--   REGLA ANTI DOBLE CONTEO — tres sub-reglas:
--
--     a) Pagos, abonos y ajustes post-corte:
--        Se incluyen SOLO SI payment_date > snp_activo.fecha_corte.
--        Todo lo anterior ya está absorbido en total_disponible del snapshot.
--
--     b) Usos de disponibilidad (reinversiones):
--        No se filtran por payment_date. Se descuentan por pertenecer al
--        snapshot_id activo (snapshot_id = snp_activo.snapshot_id).
--        Razón: un uso siempre se registra contra el snapshot ACTIVO en
--        su momento — es post-corte por definición.
--
--     c) Cierre del ciclo:
--        Al crear el siguiente snapshot, total_disponible_nuevo = saldo_disponible_hoy.
--        Ese valor ya incorpora los movimientos post-corte, por lo que al activar
--        el nuevo snapshot dichos movimientos quedan absorbidos y su
--        payment_date <= nueva fecha_corte → dejan de contarse como post-corte.
--        Ningún movimiento puede entrar al cálculo dos veces.
--
-- CONVENCIÓN DE SIGNOS en availability_adjustments.amount:
--   + positivo  → aumenta disponibilidad (GMF, GMF_AJUSTE, GIRO_DIRECTO,
--                 INGRESO_CAPITAL, TRASLADO_ENTRADA)
--   − negativo  → reduce disponibilidad  (RETIRO, TRASLADO_SALIDA,
--                 GMF_CORRECCION cuando corrige un exceso)
--   Regla: el signo económico correcto DEBE almacenarse en el dato.
--   Esta VIEW hace SUM(amount) directo — no aplica CASE por concepto.
--
-- SEPARACIÓN GMF_USO vs GMF_AJUSTE:
--   GMF_USO    → uso_disponibilidad.gmf  (deducido con la reinversión)
--   GMF_AJUSTE → availability_adjustments con concepto IN ('GMF','GMF_AJUSTE')
--                y amount > 0  (aumenta disponibilidad al recibir pago/abono)
--   GMF_CORRECCION → availability_adjustments con concepto = 'GMF_CORRECCION'
--                y amount < 0  (corrige un GMF_AJUSTE excesivo)
--
-- ABONOS PARCIALES — base para disponibilidad:
--   Se usa partial_payments.abono (monto cash recibido del pagador),
--   NO pv_abono. Razón: el inversionista recibe el efectivo completo;
--   la distinción capital/rendimiento es solo contable.
--   Fuente Excel verificada: columna abonos_periodo en SNAPSHOT_DISPONIBILIDAD
--   usa el monto cash (verificado SNP-001 Jimmy al centavo).
--
-- CONSTRAINT — máximo 1 snapshot ACTIVO por comprador:
--   Ver índice único al final: snp_disponibilidad_unique_activo
--   CREATE UNIQUE INDEX ON snapshots_disponibilidad (buyer_tax_id) WHERE estado='ACTIVO'
--
-- ESTADOS DE DISPONIBILIDAD:
--   DISPONIBLE   → saldo_disponible_hoy > 0
--   AGOTADO      → saldo_disponible_hoy = 0
--   SOBREGIRO    → saldo_disponible_hoy < 0  (alerta — no debería ocurrir)
--   SIN_SNAPSHOT → no existe snapshot activo para este comprador
-- =============================================================================


-- =============================================================================
-- CONSTRAINT ÚNICO — 1 snapshot ACTIVO por comprador
-- Ejecutar una sola vez contra el schema. No es parte del VIEW en sí,
-- pero es pre-condición del sistema. Dejarlo documentado aquí.
-- =============================================================================
-- CREATE UNIQUE INDEX IF NOT EXISTS snp_disponibilidad_unique_activo
--   ON public.snapshots_disponibilidad (buyer_tax_id)
--   WHERE estado = 'ACTIVO';


CREATE OR REPLACE VIEW public.disponibilidad_por_comprador AS

WITH

-- ---------------------------------------------------------------------------
-- CTE 1: snapshot activo por comprador
--
-- Debe existir EXACTAMENTE 1 por buyer_tax_id (garantizado por el índice único
-- snp_disponibilidad_unique_activo). DISTINCT ON es defensa adicional:
-- si por algún bug hubiera dos, toma el de fecha_corte más reciente.
-- ---------------------------------------------------------------------------
snp_activo AS (
  SELECT DISTINCT ON (buyer_tax_id)
    snapshot_id,
    buyer_tax_id,
    fecha_corte,
    total_disponible
  FROM public.snapshots_disponibilidad
  WHERE estado = 'ACTIVO'
  ORDER BY buyer_tax_id, fecha_corte DESC
),

-- ---------------------------------------------------------------------------
-- CTE 2: usos del snapshot activo — siempre post-corte por definición
--
-- Todo uso en uso_disponibilidad.snapshot_id = snp_activo.snapshot_id
-- ocurrió DESPUÉS del fecha_corte (el snapshot era ACTIVO cuando se registró).
-- Descuenta: monto_usado_pv + gmf (GMF_USO deducido al reinvertir).
--
-- gmf en uso_disponibilidad se calcula en el Server Action al INSERT:
--   si days_from_trade < 40 (estrictamente):
--     gmf = pv_buyer_pricing × 0.004
--   si days_from_trade >= 40:
--     gmf = 0
-- ---------------------------------------------------------------------------
usos_snp_activo AS (
  SELECT
    u.snapshot_id,
    u.buyer_tax_id,
    COUNT(*)                                         AS num_usos,
    SUM(u.monto_usado_pv)                            AS total_pv_usado,
    SUM(COALESCE(u.gmf, 0))                          AS total_gmf_uso,
    SUM(u.monto_usado_pv + COALESCE(u.gmf, 0))       AS total_deducido
  FROM public.uso_disponibilidad u
  GROUP BY u.snapshot_id, u.buyer_tax_id
),

-- ---------------------------------------------------------------------------
-- CTE 3: pagos totales post-corte (OPERATIVOS — incluidos en saldo_disponible)
--
-- full_payments.payout_to_buyer = lo que SuCapital gira al comprador.
-- Solo los pagos con payment_date > fecha_corte del snapshot activo.
-- Ruta FK: full_payments → tranches.tranche_doc_number → tranches.buyer_tax_id
-- ---------------------------------------------------------------------------
pagos_post_corte AS (
  SELECT
    t.buyer_tax_id,
    COUNT(fp.id)                  AS num_pagos_post,
    SUM(fp.payout_to_buyer)       AS total_pagos_post
  FROM public.full_payments fp
  JOIN public.tranches t
    ON fp.tranche_doc_number = t.tranche_doc_number
  JOIN snp_activo sa
    ON t.buyer_tax_id = sa.buyer_tax_id
  WHERE fp.payment_date > sa.fecha_corte
  GROUP BY t.buyer_tax_id
),

-- ---------------------------------------------------------------------------
-- CTE 4: abonos parciales post-corte (OPERATIVOS — incluidos en saldo_disponible)
--
-- Usa partial_payments.abono (monto cash recibido del pagador).
-- NO usa pv_abono — el inversionista recibe el efectivo completo.
-- Ruta FK: partial_payments → tranches.tranche_doc_number → tranches.buyer_tax_id
-- ---------------------------------------------------------------------------
abonos_post_corte AS (
  SELECT
    t.buyer_tax_id,
    COUNT(pp.id)            AS num_abonos_post,
    SUM(pp.abono)           AS total_abonos_post
  FROM public.partial_payments pp
  JOIN public.tranches t
    ON pp.tranche_doc_number = t.tranche_doc_number
  JOIN snp_activo sa
    ON t.buyer_tax_id = sa.buyer_tax_id
  WHERE pp.payment_date > sa.fecha_corte
  GROUP BY t.buyer_tax_id
),

-- ---------------------------------------------------------------------------
-- CTE 5: ajustes de disponibilidad post-corte (OPERATIVOS — incluidos en saldo)
--
-- TODOS los ajustes afectan disponibilidad. No hay filtro por afecta_utilidad.
-- El signo económico correcto debe estar almacenado en amount:
--   + positivo: GMF, GMF_AJUSTE, GIRO_DIRECTO, INGRESO_CAPITAL, TRASLADO_ENTRADA
--   − negativo: RETIRO, TRASLADO_SALIDA, GMF_CORRECCION (si corrige exceso)
--
-- SUM(amount) directo: sin CASE. La convención de signo está en el dato.
--
-- Nota: availability_adjustments.snapshot_id (si existe) no se usa aquí
-- para filtrar — usamos payment_date > fecha_corte para rigor temporal.
-- ---------------------------------------------------------------------------
ajustes_post_corte AS (
  SELECT
    aa.buyer_tax_id,
    COUNT(aa.id)          AS num_ajustes_post,
    SUM(aa.amount)        AS total_ajustes_post
  FROM public.availability_adjustments aa
  JOIN snp_activo sa
    ON aa.buyer_tax_id = sa.buyer_tax_id
  WHERE aa.payment_date > sa.fecha_corte
  GROUP BY aa.buyer_tax_id
),

-- ---------------------------------------------------------------------------
-- CTE 6: desglose GMF dentro de ajustes post-corte (solo para auditoría)
--
-- Separa GMF_AJUSTE (crédito) y GMF_CORRECCION (corrección) para trazabilidad.
-- No afecta el cálculo de saldo_disponible — solo se expone en columnas de detalle.
-- ---------------------------------------------------------------------------
gmf_ajuste_post AS (
  SELECT
    aa.buyer_tax_id,
    SUM(CASE WHEN aa.concepto IN ('GMF','GMF_AJUSTE') THEN aa.amount ELSE 0 END)
                          AS gmf_ajuste_acumulado,
    SUM(CASE WHEN aa.concepto = 'GMF_CORRECCION'     THEN aa.amount ELSE 0 END)
                          AS gmf_correcciones_acumuladas
  FROM public.availability_adjustments aa
  JOIN snp_activo sa
    ON aa.buyer_tax_id = sa.buyer_tax_id
  WHERE aa.payment_date > sa.fecha_corte
    AND aa.concepto IN ('GMF', 'GMF_AJUSTE', 'GMF_CORRECCION')
  GROUP BY aa.buyer_tax_id
),

-- ---------------------------------------------------------------------------
-- CTE 7a: utilidad ejecutada — pagos totales (histórico completo)
--
-- Ganancia real por tranche cerrado = payout_to_buyer - pv_settled
-- Incluye TODOS los pagos (pre y post corte) — es métrica histórica acumulada.
-- ---------------------------------------------------------------------------
util_pagos AS (
  SELECT
    t.buyer_tax_id,
    SUM(fp.payout_to_buyer - fp.pv_settled)    AS utilidad
  FROM public.full_payments fp
  JOIN public.tranches t
    ON fp.tranche_doc_number = t.tranche_doc_number
  GROUP BY t.buyer_tax_id
),

-- ---------------------------------------------------------------------------
-- CTE 7b: utilidad ejecutada — abonos parciales (histórico completo)
--
-- Ganancia real por abono = abono_cash - pv_abono
-- (lo que superó la recuperación de capital)
-- ---------------------------------------------------------------------------
util_abonos AS (
  SELECT
    t.buyer_tax_id,
    SUM(pp.abono - COALESCE(pp.pv_abono, 0))    AS utilidad
  FROM public.partial_payments pp
  JOIN public.tranches t
    ON pp.tranche_doc_number = t.tranche_doc_number
  GROUP BY t.buyer_tax_id
),

-- ---------------------------------------------------------------------------
-- CTE 7c: utilidad ejecutada — ajustes con afecta_utilidad (histórico completo)
--
-- Solo los ajustes donde afecta_utilidad = true (ej: GMF, GMF_AJUSTE).
-- GIRO_DIRECTO, INGRESO_CAPITAL, RETIRO, TRASLADOS → afecta_utilidad = false
-- → no cuentan como utilidad aunque sí afectan disponibilidad.
-- SUM(amount) directo — el signo económico está en el dato.
-- ---------------------------------------------------------------------------
util_ajustes AS (
  SELECT
    aa.buyer_tax_id,
    SUM(aa.amount)    AS utilidad
  FROM public.availability_adjustments aa
  WHERE aa.afecta_utilidad = true
  GROUP BY aa.buyer_tax_id
)


-- =============================================================================
-- SELECT PRINCIPAL
-- =============================================================================
SELECT

  -- -------------------------------------------------------------------------
  -- IDENTIFICACIÓN
  -- -------------------------------------------------------------------------
  c.tax_id                                          AS buyer_tax_id,
  c.legal_name                                      AS nombre_comprador,
  c.email_main                                      AS email_comprador,
  c.cell_main                                       AS telefono_comprador,

  -- -------------------------------------------------------------------------
  -- SNAPSHOT ACTIVO (punto de partida congelado)
  -- -------------------------------------------------------------------------
  sa.snapshot_id,
  sa.fecha_corte,
  COALESCE(sa.total_disponible, 0)                  AS total_disponible_snapshot,

  -- -------------------------------------------------------------------------
  -- MOVIMIENTOS POST-CORTE (todos operativos — NO meramente informativos)
  -- -------------------------------------------------------------------------
  COALESCE(ppc.num_pagos_post,    0)                AS num_pagos_post_corte,
  COALESCE(ppc.total_pagos_post,  0)                AS pagos_post_corte,

  COALESCE(apc.num_abonos_post,   0)                AS num_abonos_post_corte,
  COALESCE(apc.total_abonos_post, 0)                AS abonos_post_corte,

  COALESCE(ajpc.num_ajustes_post,   0)              AS num_ajustes_post_corte,
  COALESCE(ajpc.total_ajustes_post, 0)              AS ajustes_post_corte,

  -- Desglose GMF dentro de ajustes (auditoría)
  COALESCE(gaf.gmf_ajuste_acumulado,        0)      AS gmf_ajuste_post_corte,
  COALESCE(gaf.gmf_correcciones_acumuladas, 0)      AS gmf_correcciones_post_corte,

  -- -------------------------------------------------------------------------
  -- USOS POST-CORTE (reinversiones deducidas dinámicamente)
  -- Vinculados al snapshot activo — son post-corte por definición.
  -- -------------------------------------------------------------------------
  COALESCE(ua.num_usos,       0)                    AS num_reinversiones_post_corte,
  COALESCE(ua.total_pv_usado, 0)                    AS pv_reinvertido_post_corte,
  COALESCE(ua.total_gmf_uso,  0)                    AS gmf_uso_post_corte,
  COALESCE(ua.total_deducido, 0)                    AS total_deducido_post_corte,

  -- -------------------------------------------------------------------------
  -- SALDO DISPONIBLE HOY — FÓRMULA MODELO B
  --
  --   saldo_disponible_hoy =
  --       total_disponible_snapshot        (congelado al corte)
  --     + pagos_post_corte                 (full_payments.payout_to_buyer)
  --     + abonos_post_corte                (partial_payments.abono, cash)
  --     + ajustes_post_corte               (SUM con signo económico en dato)
  --     - total_deducido_post_corte        (uso_disponibilidad: pv + gmf_uso)
  -- -------------------------------------------------------------------------
  COALESCE(sa.total_disponible,       0)
    + COALESCE(ppc.total_pagos_post,  0)
    + COALESCE(apc.total_abonos_post, 0)
    + COALESCE(ajpc.total_ajustes_post, 0)
    - COALESCE(ua.total_deducido,     0)              AS saldo_disponible_hoy,

  -- -------------------------------------------------------------------------
  -- ESTADO DE DISPONIBILIDAD
  -- -------------------------------------------------------------------------
  CASE
    WHEN sa.snapshot_id IS NULL
      THEN 'SIN_SNAPSHOT'
    WHEN (
      COALESCE(sa.total_disponible,       0)
        + COALESCE(ppc.total_pagos_post,  0)
        + COALESCE(apc.total_abonos_post, 0)
        + COALESCE(ajpc.total_ajustes_post, 0)
        - COALESCE(ua.total_deducido,     0)
    ) > 0
      THEN 'DISPONIBLE'
    WHEN (
      COALESCE(sa.total_disponible,       0)
        + COALESCE(ppc.total_pagos_post,  0)
        + COALESCE(apc.total_abonos_post, 0)
        + COALESCE(ajpc.total_ajustes_post, 0)
        - COALESCE(ua.total_deducido,     0)
    ) = 0
      THEN 'AGOTADO'
    ELSE 'SOBREGIRO'
  END                                               AS estado_disponibilidad,

  -- -------------------------------------------------------------------------
  -- UTILIDAD EJECUTADA (histórica acumulada — toda la vida del comprador)
  -- Independiente del ciclo de snapshots.
  -- -------------------------------------------------------------------------
  COALESCE(up.utilidad, 0)
    + COALESCE(ua2.utilidad, 0)
    + COALESCE(uaj.utilidad, 0)                     AS utilidad_ejecutada,

  -- Desglose para auditoría
  COALESCE(up.utilidad,  0)                         AS util_pagos_totales,
  COALESCE(ua2.utilidad, 0)                         AS util_abonos_parciales,
  COALESCE(uaj.utilidad, 0)                         AS util_ajustes_gmf

FROM public.counterparties c

-- Solo compradores
WHERE c.is_buyer = true

-- Snapshot activo (LEFT: comprador puede no tener snapshot todavía)
LEFT JOIN snp_activo sa
  ON c.tax_id = sa.buyer_tax_id

-- Usos del snapshot activo (post-corte por definición)
LEFT JOIN usos_snp_activo ua
  ON sa.snapshot_id  = ua.snapshot_id
 AND sa.buyer_tax_id = ua.buyer_tax_id

-- Movimientos post-corte operativos
LEFT JOIN pagos_post_corte ppc
  ON c.tax_id = ppc.buyer_tax_id

LEFT JOIN abonos_post_corte apc
  ON c.tax_id = apc.buyer_tax_id

LEFT JOIN ajustes_post_corte ajpc
  ON c.tax_id = ajpc.buyer_tax_id

LEFT JOIN gmf_ajuste_post gaf
  ON c.tax_id = gaf.buyer_tax_id

-- Utilidad ejecutada
LEFT JOIN util_pagos up
  ON c.tax_id = up.buyer_tax_id

LEFT JOIN util_abonos ua2
  ON c.tax_id = ua2.buyer_tax_id

LEFT JOIN util_ajustes uaj
  ON c.tax_id = uaj.buyer_tax_id

ORDER BY c.legal_name;


-- =============================================================================
-- VIEW DEPENDIENTE: proximo_snapshot_preview
--
-- Muestra qué valor tendría total_disponible si se cortara un nuevo snapshot
-- ahora mismo. Bajo Modelo B:
--
--   total_disponible_nuevo = saldo_disponible_hoy
--
-- Razón: saldo_disponible_hoy ya incorpora todos los movimientos post-corte.
-- Al crear el nuevo snapshot, esos movimientos quedan absorbidos y dejan
-- de contarse como post-corte. El nuevo saldo de partida es exactamente
-- saldo_disponible_hoy del snapshot anterior.
--
-- Columnas de desglose (G, H, I, J del Excel) quedan para trazabilidad.
-- =============================================================================
CREATE OR REPLACE VIEW public.proximo_snapshot_preview AS
SELECT
  d.buyer_tax_id,
  d.nombre_comprador,

  -- Snapshot que se cerraría
  d.snapshot_id                             AS snapshot_anterior_id,
  d.fecha_corte                             AS fecha_corte_anterior,

  -- Desglose de los movimientos que entrarían al nuevo snapshot
  -- (equivalentes a columnas G, H, I, J del Excel SNAPSHOT_DISPONIBILIDAD)
  d.total_disponible_snapshot               AS saldo_snp_anterior,         -- F
  d.pagos_post_corte,                                                        -- G
  d.abonos_post_corte,                                                       -- H
  d.ajustes_post_corte,                                                      -- I (con signo)
  d.total_deducido_post_corte               AS usos_snp_anterior,           -- J

  -- TOTAL_DISPONIBLE del nuevo snapshot = saldo_disponible_hoy
  d.saldo_disponible_hoy                    AS total_disponible_nuevo,

  CURRENT_DATE                              AS fecha_corte_nueva

FROM public.disponibilidad_por_comprador d
WHERE d.estado_disponibilidad != 'SIN_SNAPSHOT';


-- =============================================================================
-- ÍNDICES DE SOPORTE
-- =============================================================================

-- CTE snp_activo: estado + buyer + fecha_corte DESC
CREATE INDEX IF NOT EXISTS snp_disponibilidad_activo_buyer_idx
  ON public.snapshots_disponibilidad (buyer_tax_id, fecha_corte DESC)
  WHERE estado = 'ACTIVO';

-- UNIQUE: máximo 1 ACTIVO por comprador
-- (comentado: ejecutar una vez en migración inicial, no en cada deploy de VIEW)
-- CREATE UNIQUE INDEX IF NOT EXISTS snp_disponibilidad_unique_activo
--   ON public.snapshots_disponibilidad (buyer_tax_id)
--   WHERE estado = 'ACTIVO';

-- CTE usos_snp_activo: agrupación por snapshot + buyer
CREATE INDEX IF NOT EXISTS uso_disp_snapshot_buyer_idx
  ON public.uso_disponibilidad (snapshot_id, buyer_tax_id);

-- CTEs pagos/abonos post-corte: filtro por payment_date
CREATE INDEX IF NOT EXISTS full_payments_payment_date_idx
  ON public.full_payments (payment_date);

CREATE INDEX IF NOT EXISTS partial_payments_payment_date_idx
  ON public.partial_payments (payment_date);

-- CTE ajustes post-corte: filtro por buyer + fecha
CREATE INDEX IF NOT EXISTS availability_adj_buyer_date_idx
  ON public.availability_adjustments (buyer_tax_id, payment_date);

-- CTE utilidad: filtro por afecta_utilidad = true
CREATE INDEX IF NOT EXISTS availability_adj_afecta_util_idx
  ON public.availability_adjustments (buyer_tax_id)
  WHERE afecta_utilidad = true;

-- CTE gmf_ajuste_post: filtro por concepto GMF
CREATE INDEX IF NOT EXISTS availability_adj_concepto_idx
  ON public.availability_adjustments (buyer_tax_id, concepto)
  WHERE concepto IN ('GMF', 'GMF_AJUSTE', 'GMF_CORRECCION');


-- =============================================================================
-- VALIDACIONES PRE-SEEDER
-- (Queries de verificación — ejecutar antes del seeder, no en producción)
-- =============================================================================

-- V0: unicidad de tranche_doc_number (pre-condición del schema)
--
-- El schema tiene UNIQUE en tranches.tranche_doc_number.
-- Esta validación debe correr antes de cada seeder para detectar
-- errores de nomenclatura en la macro de auto-generación de IDs.
--
-- HISTORIAL: en la auditoría V2 del 2026-04-28 se detectó que FE-644/01
-- aparecía 3 veces (op=34 correcto; op=35 FERG-89 y FERG-90 con nombre erróneo).
-- El error fue corregido en la fuente Excel antes del seeder:
--   Excel row 146 / op=35 / FERG-89: corregido → FERG-89
--   Excel row 147 / op=35 / FERG-90: corregido → FERG-90
-- Revalidado 2026-04-28: 175/175 tranche_doc_number únicos ✅
-- Esta validación permanece para evitar recurrencias.
--
-- SELECT tranche_doc_number, COUNT(*) AS cnt
-- FROM public.tranches
-- GROUP BY tranche_doc_number
-- HAVING COUNT(*) > 1;
-- → debe retornar 0 filas antes de correr el seeder

-- V1: máximo 1 snapshot ACTIVO por comprador
-- SELECT buyer_tax_id, COUNT(*) AS cnt
-- FROM public.snapshots_disponibilidad
-- WHERE estado = 'ACTIVO'
-- GROUP BY buyer_tax_id
-- HAVING COUNT(*) > 1;
-- → debe retornar 0 filas

-- V2: todos los usos referencian un snapshot existente
-- SELECT u.uso_id, u.snapshot_id
-- FROM public.uso_disponibilidad u
-- LEFT JOIN public.snapshots_disponibilidad s ON u.snapshot_id = s.snapshot_id
-- WHERE s.snapshot_id IS NULL;
-- → debe retornar 0 filas

-- V3: convención de signos en availability_adjustments
-- (RETIRO y TRASLADO_SALIDA deben tener amount < 0)
-- SELECT id, concepto, amount
-- FROM public.availability_adjustments
-- WHERE concepto IN ('RETIRO','TRASLADO_SALIDA') AND amount > 0;
-- → debe retornar 0 filas

-- V4: los 3 ajustes GMF del checklist pre-seeder (Sección 13 del contrato)
-- deben estar registrados antes de correr el seeder:
-- SELECT concepto, amount, payment_date, buyer_tax_id
-- FROM public.availability_adjustments
-- WHERE buyer_tax_id = 16798861
--   AND concepto IN ('GMF','GMF_CORRECCION')
--   AND payment_date BETWEEN '2026-03-13' AND '2026-03-30';
-- Resultado esperado:
--   GMF_CORRECCION  -669.62   2026-03-13   16798861
--   GMF           +8318.52   2026-03-30   16798861
--   GMF             +79.59   2026-03-30   16798861

-- V5: neto GMF JF post-ajustes (incremento de +7,728.49 respecto al estado anterior)
-- SELECT buyer_tax_id, SUM(amount) AS neto
-- FROM public.availability_adjustments
-- WHERE buyer_tax_id = 16798861
--   AND concepto IN ('GMF','GMF_CORRECCION')
-- GROUP BY buyer_tax_id;
-- → verificar contra línea base conocida + 7728.49

-- V6: CAPITALES — GMF_USO correctos (no requieren corrección)
-- SELECT tranche_doc_number, amount
-- FROM public.availability_adjustments
-- WHERE buyer_tax_id = 901298210 AND concepto = 'GMF';
-- Esperado: BE-7674/01=81454.81, BE-7676/01=16881.42,
--           BE-7677/01=14353.31, BE-7690/01=47310.46
-- =============================================================================
