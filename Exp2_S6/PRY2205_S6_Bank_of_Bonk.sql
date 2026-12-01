SET DEFINE ON
SET AUTOCOMMIT OFF
WHENEVER SQLERROR EXIT FAILURE ROLLBACK

SELECT INITCAP(TRIM(TRIM(c.pnombre) || ' ' || TRIM(c.appaterno) || ' ' || TRIM(c.apmaterno))) AS "Nombre Cliente",
       TO_CHAR(c.numrun, 'FM9G999G999G990', 'NLS_NUMERIC_CHARACTERS='',.''')
           || '-' || UPPER(c.dvrun) AS "RUT Cliente",
       TO_CHAR(c.fecha_inscripcion, 'MON-YYYY', 'NLS_DATE_LANGUAGE=SPANISH') AS "Fecha Inscripción",
       CASE
           WHEN c.cod_region IN (1, 2, 3, 4, 15) THEN 'Zona Norte'
           WHEN c.cod_region IN (5, 6, 7, 8, 13, 16) THEN 'Zona Centro'
           WHEN c.cod_region IN (9, 10, 11, 12, 14) THEN 'Zona Sur'
           ELSE 'Sin Clasificar'
       END AS "Zona cliente",
       tipo.nombre_tipo_cliente AS "Tipo cliente",
       COUNT(*) AS "Transacciones",
       t.nro_tarjeta AS "Número tarjeta",
       '$' || TO_CHAR(t.cupo_compra, 'FM999G999G999G990', 'NLS_NUMERIC_CHARACTERS='',.''') AS "Cupo compra",
       '$' || TO_CHAR(t.cupo_disp_compra, 'FM999G999G999G990', 'NLS_NUMERIC_CHARACTERS='',.''') AS "Cupo disponible",
       NVL(ROUND(t.cupo_disp_compra * 100 / NULLIF(t.cupo_compra, 0)), 0) AS "Disponibilidad %"
FROM cliente c
JOIN tipo_cliente tipo ON tipo.cod_tipo_cliente = c.cod_tipo_cliente
JOIN tarjeta_cliente t ON t.numrun = c.numrun
JOIN transaccion_tarjeta_cliente tr ON tr.nro_tarjeta = t.nro_tarjeta
WHERE tr.fecha_transaccion >= ADD_MONTHS(TRUNC(SYSDATE, 'YYYY'), -12)
  AND tr.fecha_transaccion < TRUNC(SYSDATE, 'YYYY')
  AND t.nro_tarjeta IN (
      -- INTERSECT conserva las tarjetas que aparecen en los dos grupos.
      SELECT nro_tarjeta
      FROM transaccion_tarjeta_cliente
      WHERE fecha_transaccion >= ADD_MONTHS(TRUNC(SYSDATE, 'YYYY'), -12)
        AND fecha_transaccion < TRUNC(SYSDATE, 'YYYY')
      GROUP BY nro_tarjeta
      HAVING COUNT(*) >= &minimo_transacciones
      INTERSECT
      SELECT a.nro_tarjeta
      FROM transaccion_tarjeta_cliente a
      JOIN tipo_transaccion_tarjeta tt ON tt.cod_tptran_tarjeta = a.cod_tptran_tarjeta
      WHERE a.fecha_transaccion >= ADD_MONTHS(TRUNC(SYSDATE, 'YYYY'), -12)
        AND a.fecha_transaccion < TRUNC(SYSDATE, 'YYYY')
        AND tt.nombre_tptran_tarjeta IN ('Avance en Efectivo', 'Súper Avance en Efectivo')
  )
GROUP BY c.numrun, c.dvrun, c.pnombre, c.appaterno, c.apmaterno, c.fecha_inscripcion,
         c.cod_region, tipo.nombre_tipo_cliente, t.nro_tarjeta, t.cupo_compra, t.cupo_disp_compra
ORDER BY "Transacciones" DESC, "Zona cliente", "Nombre Cliente";

DELETE FROM resumen_compra_avance_puntos;

INSERT INTO resumen_compra_avance_puntos
    (run_cliente, nombre_cliente, monto_compras_avances, categorizacion_cliente, puntos)
SELECT TO_CHAR(datos.numrun, 'FM00G000G000', 'NLS_NUMERIC_CHARACTERS='',.''')
           || '-' || LOWER(datos.dvrun) AS run_cliente,
       datos.nombre AS nombre_cliente,
       '$' || TO_CHAR(datos.monto, 'FM999G999G999G990', 'NLS_NUMERIC_CHARACTERS='',.''') AS monto_compras_avances,
       CASE
           WHEN datos.monto < 100000 THEN 'SIN CATEGORIA'
           WHEN datos.monto <= 1000000 THEN 'BRONCE'
           WHEN datos.monto <= 4000000 THEN 'PLATA'
           WHEN datos.monto <= 8000000 THEN 'SILVER'
           WHEN datos.monto <= 15000000 THEN 'GOLD'
           ELSE 'PLATINUM'
       END AS categorizacion_cliente,
       0 AS puntos
FROM (
    SELECT c.numrun, c.dvrun,
           INITCAP(TRIM(TRIM(c.pnombre) || ' ' ||
               CASE WHEN TRIM(c.snombre) IS NOT NULL THEN TRIM(c.snombre) || ' ' END ||
               TRIM(c.appaterno) || ' ' || TRIM(c.apmaterno))) AS nombre,
           NVL(SUM(tr.monto_total_transaccion), 0) AS monto
    FROM cliente c
    JOIN tarjeta_cliente t ON t.numrun = c.numrun
    -- El filtro va en el JOIN para conservar a los clientes con tarjeta sin movimientos.
    LEFT JOIN transaccion_tarjeta_cliente tr
        ON tr.nro_tarjeta = t.nro_tarjeta
       AND tr.fecha_transaccion >= ADD_MONTHS(TRUNC(SYSDATE, 'YYYY'), -12)
       AND tr.fecha_transaccion < TRUNC(SYSDATE, 'YYYY')
    WHERE c.fecha_inscripcion >= ADD_MONTHS(TRUNC(SYSDATE, 'YYYY'), -120)
      AND c.fecha_inscripcion < TRUNC(SYSDATE, 'YYYY')
    GROUP BY c.numrun, c.dvrun, c.pnombre, c.snombre, c.appaterno, c.apmaterno
) datos;

SELECT run_cliente, nombre_cliente, monto_compras_avances, categorizacion_cliente, puntos
FROM resumen_compra_avance_puntos
ORDER BY nombre_cliente;


UPDATE resumen_compra_avance_puntos r
SET puntos = (
    SELECT ROUND(NVL(SUM(tr.monto_total_transaccion), 0) * 250 / 10000)
    FROM tarjeta_cliente t
    JOIN transaccion_tarjeta_cliente tr ON tr.nro_tarjeta = t.nro_tarjeta
    WHERE t.numrun = TO_NUMBER(REPLACE(SUBSTR(r.run_cliente, 1, LENGTH(r.run_cliente) - 2), '.'))
      AND tr.fecha_transaccion >= ADD_MONTHS(TRUNC(SYSDATE, 'YYYY'), -12)
      AND tr.fecha_transaccion < TRUNC(SYSDATE, 'YYYY')
)
WHERE r.categorizacion_cliente <> 'SIN CATEGORIA'
  AND TO_NUMBER(REPLACE(SUBSTR(r.run_cliente, 1, LENGTH(r.run_cliente) - 2), '.')) IN (
      SELECT numrun
      FROM tarjeta_cliente
      GROUP BY numrun
      HAVING MAX(cupo_compra) >= 1000000
  );

SELECT run_cliente, nombre_cliente, monto_compras_avances, categorizacion_cliente, puntos
FROM resumen_compra_avance_puntos
ORDER BY nombre_cliente;

COMMIT;
