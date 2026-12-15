PROMPT BLOQUE 1 | ADMIN | Usuarios y roles
SHOW USER
WHENEVER SQLERROR EXIT FAILURE ROLLBACK
SET DEFINE ON
SET ECHO OFF
SET VERIFY OFF

DECLARE
    existentes NUMBER;
BEGIN
    SELECT COUNT(*) INTO existentes
    FROM dba_roles
    WHERE role IN ('PRY2205_ROL_D', 'PRY2205_ROL_C');

    IF existentes > 0 THEN
        RAISE_APPLICATION_ERROR(-20001, 'Ya existe un rol del encargo. Comprueba si pertenece a la semana 8 o si ya instalaste la EFT.');
    END IF;
END;
/

ACCEPT clave_eft CHAR PROMPT 'Clave para el propietario: ' HIDE
ACCEPT clave_des CHAR PROMPT 'Clave para el desarrollador: ' HIDE
ACCEPT clave_con CHAR PROMPT 'Clave para consulta: ' HIDE

DECLARE
    PROCEDURE validar_clave(cuenta VARCHAR2, clave VARCHAR2) IS
    BEGIN
        IF clave IS NULL OR LENGTH(clave) < 12
           OR REGEXP_COUNT(clave, '[[:upper:]]', 1, 'c') < 2
           OR REGEXP_COUNT(clave, '[[:lower:]]', 1, 'c') < 1
           OR REGEXP_COUNT(clave, '[[:digit:]]') < 2
           OR INSTR(UPPER(clave), cuenta) > 0 THEN
            RAISE_APPLICATION_ERROR(-20002, 'Revisa los requisitos de la clave de ' || cuenta);
        END IF;
    END;
BEGIN
    validar_clave('PRY2205_EFT', q'~&clave_eft~');
    validar_clave('PRY2205_EFT_DES', q'~&clave_des~');
    validar_clave('PRY2205_EFT_CON', q'~&clave_con~');
END;
/

CREATE USER PRY2205_EFT IDENTIFIED BY "&clave_eft"
    DEFAULT TABLESPACE DATA TEMPORARY TABLESPACE TEMP QUOTA 10M ON DATA;
CREATE USER PRY2205_EFT_DES IDENTIFIED BY "&clave_des"
    DEFAULT TABLESPACE DATA TEMPORARY TABLESPACE TEMP QUOTA 10M ON DATA;
CREATE USER PRY2205_EFT_CON IDENTIFIED BY "&clave_con"
    DEFAULT TABLESPACE DATA TEMPORARY TABLESPACE TEMP QUOTA 10M ON DATA;

UNDEFINE clave_eft
UNDEFINE clave_des
UNDEFINE clave_con

CREATE ROLE PRY2205_ROL_D;
CREATE ROLE PRY2205_ROL_C;

GRANT CREATE SESSION TO PRY2205_EFT, PRY2205_EFT_DES, PRY2205_EFT_CON;
GRANT CREATE TABLE, CREATE VIEW, CREATE SEQUENCE, CREATE SYNONYM,
      CREATE PUBLIC SYNONYM TO PRY2205_EFT;
GRANT CREATE TABLE, CREATE TRIGGER, CREATE SEQUENCE TO PRY2205_EFT_DES;
GRANT PRY2205_ROL_D TO PRY2205_EFT_DES;
GRANT PRY2205_ROL_C TO PRY2205_EFT_CON;


PROMPT BLOQUE 2 | PRY2205_EFT | Accesos despues de cargar el modelo de la forma B
SHOW USER
WHENEVER SQLERROR EXIT FAILURE ROLLBACK

BEGIN
    IF USER <> 'PRY2205_EFT' THEN
        RAISE_APPLICATION_ERROR(-20003, 'Abre este bloque en PRY2205_EFT.');
    END IF;
END;
/

ALTER TABLE cobro_mensual_tarjeta MODIFY (fecha_ultimo_pago NULL);

CREATE PUBLIC SYNONYM eft_clientes FOR PRY2205_EFT.cliente;
CREATE PUBLIC SYNONYM eft_tarjetas FOR PRY2205_EFT.tarjeta_cliente;
CREATE PUBLIC SYNONYM eft_cuotas FOR PRY2205_EFT.cuota_transac_tarjeta_cliente;
CREATE PUBLIC SYNONYM eft_pagos FOR PRY2205_EFT.pago_mensual_tarjeta_cliente;
CREATE PUBLIC SYNONYM eft_cobros FOR PRY2205_EFT.cobro_mensual_tarjeta;

CREATE SYNONYM eft_tipos FOR PRY2205_EFT.tipo_cliente;
CREATE SYNONYM eft_profesiones FOR PRY2205_EFT.profesion_oficio;
CREATE SYNONYM eft_comunas FOR PRY2205_EFT.comuna;
CREATE SYNONYM eft_regiones FOR PRY2205_EFT.region;

GRANT SELECT ON cliente TO PRY2205_ROL_D;
GRANT SELECT ON tarjeta_cliente TO PRY2205_ROL_D;
GRANT SELECT ON cuota_transac_tarjeta_cliente TO PRY2205_ROL_D;
GRANT SELECT ON pago_mensual_tarjeta_cliente TO PRY2205_ROL_D;
GRANT INSERT, DELETE ON cobro_mensual_tarjeta TO PRY2205_ROL_D;
GRANT SELECT ON cobro_mensual_tarjeta TO PRY2205_EFT_DES WITH GRANT OPTION;

SELECT owner, synonym_name, table_name
FROM all_synonyms
WHERE synonym_name IN ('EFT_CUOTAS', 'EFT_TIPOS')
  AND owner IN ('PUBLIC', USER)
ORDER BY owner, synonym_name;


PROMPT BLOQUE 3 | PRY2205_EFT_DES | Cobro mensual por tarjeta
SHOW USER
WHENEVER SQLERROR EXIT FAILURE ROLLBACK
SET DEFINE ON
ACCEPT periodo CHAR PROMPT 'Periodo de cobro en formato AAAAMM: '

DECLARE
    v_mes DATE := TO_DATE('&periodo' || '01', 'FXYYYYMMDD');
    v_periodo NUMBER := TO_NUMBER(TO_CHAR(v_mes, 'YYYYMM'));
BEGIN
    IF USER <> 'PRY2205_EFT_DES' THEN
        RAISE_APPLICATION_ERROR(-20004, 'Abre este bloque en PRY2205_EFT_DES.');
    END IF;

    DELETE FROM eft_cobros WHERE fecha_proceso = v_periodo;

    INSERT INTO eft_cobros (
        fecha_proceso, nro_tarjeta, run_cliente, nombre_cliente,
        cupo_total_asignado, cupo_disponible_antes_pago, valor_pago_mes,
        saldo_pago_mes_ant, valor_total_pagar_mes, cupo_disponible_dp_pago, fecha_ultimo_pago
    )
    SELECT v_periodo AS fecha_proceso,
           t.nro_tarjeta,
           TO_CHAR(c.numrun, 'FM9999999990') || '-' || c.dvrun AS run_cliente,
           UPPER(TRIM(c.pnombre) || ' ' || TRIM(c.appaterno)) AS nombre_cliente,
           t.cupo_compra + t.cupo_super_avance AS cupo_total_asignado,
           t.cupo_disp_compra + t.cupo_disp_sp_avance AS cupo_disponible_antes_pago,
           NVL(q.cuota_mes, 0) AS valor_pago_mes,
           NVL(a.saldo_por_pagar, 0) AS saldo_pago_mes_ant,
           NVL(q.cuota_mes, 0) + NVL(a.saldo_por_pagar, 0) AS valor_total_pagar_mes,
           t.cupo_disp_compra + t.cupo_disp_sp_avance + NVL(q.cuota_mes, 0) AS cupo_disponible_dp_pago,
           p.ultimo_pago AS fecha_ultimo_pago
    FROM eft_tarjetas t
    JOIN eft_clientes c ON c.numrun = t.numrun
    LEFT JOIN (
        SELECT nro_tarjeta, ROUND(SUM(valor_cuota)) AS cuota_mes
        FROM eft_cuotas
        WHERE fecha_venc_cuota >= v_mes AND fecha_venc_cuota < ADD_MONTHS(v_mes, 1)
        GROUP BY nro_tarjeta
        HAVING SUM(valor_cuota) > 0
    ) q ON q.nro_tarjeta = t.nro_tarjeta
    LEFT JOIN (
        SELECT pm.nro_tarjeta, pm.saldo_por_pagar,
               ROW_NUMBER() OVER (PARTITION BY pm.nro_tarjeta ORDER BY pm.anno_mes_pago DESC) AS fila
        FROM eft_pagos pm
        WHERE pm.anno_mes_pago < v_periodo AND pm.fecha_pago < v_mes
    ) a ON a.nro_tarjeta = t.nro_tarjeta AND a.fila = 1
    LEFT JOIN (
        SELECT nro_tarjeta, MAX(fecha_pago) AS ultimo_pago
        FROM eft_pagos
        WHERE monto_pagado > 0 AND fecha_pago < ADD_MONTHS(v_mes, 1)
        GROUP BY nro_tarjeta
    ) p ON p.nro_tarjeta = t.nro_tarjeta
    WHERE q.cuota_mes IS NOT NULL OR NVL(a.saldo_por_pagar, 0) > 0;
END;
/
COMMIT;

GRANT SELECT ON PRY2205_EFT.cobro_mensual_tarjeta TO PRY2205_ROL_C;

SELECT fecha_proceso, nro_tarjeta, run_cliente, nombre_cliente, cupo_total_asignado,
       cupo_disponible_antes_pago, valor_pago_mes, saldo_pago_mes_ant, valor_total_pagar_mes,
       cupo_disponible_dp_pago, TO_CHAR(fecha_ultimo_pago, 'DD/MM/YY') AS fecha_ultimo_pago
FROM eft_cobros
WHERE fecha_proceso = TO_NUMBER('&periodo')
ORDER BY fecha_proceso, valor_total_pagar_mes, nro_tarjeta;
UNDEFINE periodo


PROMPT BLOQUE 4 | PRY2205_EFT | Vista de clientes
SHOW USER
WHENEVER SQLERROR EXIT FAILURE ROLLBACK

CREATE OR REPLACE VIEW vw_info_cliente_completa AS
SELECT ROW_NUMBER() OVER (ORDER BY c.numrun) AS nro,
       TO_CHAR(c.numrun, 'FM9G999G999G990', 'NLS_NUMERIC_CHARACTERS='',.''')
           || '-' || UPPER(c.dvrun) AS run_cliente,
       INITCAP(TRIM(c.pnombre) || ' ' || TRIM(c.appaterno)) AS nombre_cliente,
       tc.nombre_tipo_cliente,
       po.nombre_prof_ofic AS profesion,
       co.nombre_comuna,
       r.nombre_region,
       CASE
           WHEN c.cod_tipo_cliente BETWEEN 10 AND 20 THEN 'ALTO INGRESO'
           WHEN c.cod_tipo_cliente = 30 THEN 'MEDIO INGRESO'
           ELSE 'BAJO INGRESO'
       END AS segmento_ingreso,
       (SELECT MIN(t.nro_tarjeta)
        FROM eft_tarjetas t
        WHERE t.numrun = c.numrun
        GROUP BY t.numrun) AS numero_tarjeta
FROM eft_clientes c
JOIN eft_tipos tc ON tc.cod_tipo_cliente = c.cod_tipo_cliente
JOIN eft_profesiones po ON po.cod_prof_ofic = c.cod_prof_ofic
JOIN eft_comunas co ON co.cod_region = c.cod_region
                   AND co.cod_provincia = c.cod_provincia
                   AND co.cod_comuna = c.cod_comuna
JOIN eft_regiones r ON r.cod_region = c.cod_region
WITH READ ONLY;

CREATE OR REPLACE PUBLIC SYNONYM eft_info_clientes FOR PRY2205_EFT.vw_info_cliente_completa;
GRANT SELECT ON vw_info_cliente_completa TO PRY2205_ROL_C;

SELECT * FROM eft_info_clientes ORDER BY nro;


PROMPT BLOQUE 5 | PRY2205_EFT | Plan antes y despues del indice
SHOW USER
WHENEVER SQLERROR EXIT FAILURE ROLLBACK

EXPLAIN PLAN SET STATEMENT_ID = 'EFT_ANTES' FOR
SELECT * FROM eft_info_clientes ORDER BY nro;

SELECT plan_table_output
FROM TABLE(DBMS_XPLAN.DISPLAY('PLAN_TABLE', 'EFT_ANTES', 'TYPICAL'));

CREATE INDEX idx_eft_tarjeta_run_numero ON tarjeta_cliente (numrun, nro_tarjeta);

EXPLAIN PLAN SET STATEMENT_ID = 'EFT_DESPUES' FOR
SELECT * FROM eft_info_clientes ORDER BY nro;

SELECT plan_table_output
FROM TABLE(DBMS_XPLAN.DISPLAY('PLAN_TABLE', 'EFT_DESPUES', 'TYPICAL'));


PROMPT BLOQUE 6 | PRY2205_EFT_CON | Consulta de los dos informes
SHOW USER
SET DEFINE ON
ACCEPT periodo_consulta CHAR PROMPT 'Periodo para consultar los cobros (AAAAMM): '

SELECT fecha_proceso, nro_tarjeta, run_cliente, nombre_cliente, cupo_total_asignado,
       cupo_disponible_antes_pago, valor_pago_mes, saldo_pago_mes_ant, valor_total_pagar_mes,
       cupo_disponible_dp_pago, TO_CHAR(fecha_ultimo_pago, 'DD/MM/YY') AS fecha_ultimo_pago
FROM eft_cobros
WHERE fecha_proceso = TO_NUMBER('&periodo_consulta')
ORDER BY fecha_proceso, valor_total_pagar_mes, nro_tarjeta;

SELECT COUNT(*) AS tarjetas_cobradas, SUM(valor_total_pagar_mes) AS cobro_total
FROM eft_cobros
WHERE fecha_proceso = TO_NUMBER('&periodo_consulta');

SHOW USER
SELECT * FROM eft_info_clientes ORDER BY nro;
SELECT COUNT(*) AS clientes_en_vista FROM eft_info_clientes;
UNDEFINE periodo_consulta
