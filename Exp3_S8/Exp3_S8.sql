SET DEFINE ON
SET VERIFY OFF
SET ECHO OFF
WHENEVER SQLERROR EXIT FAILURE ROLLBACK

ACCEPT clave_user1 CHAR PROMPT 'Crea la clave de PRY2205_USER1: ' HIDE
CREATE USER PRY2205_USER1 IDENTIFIED BY "&clave_user1"
    DEFAULT TABLESPACE DATA TEMPORARY TABLESPACE TEMP QUOTA 50M ON DATA;
UNDEFINE clave_user1

ACCEPT clave_user2 CHAR PROMPT 'Crea la clave de PRY2205_USER2: ' HIDE
CREATE USER PRY2205_USER2 IDENTIFIED BY "&clave_user2"
    DEFAULT TABLESPACE DATA TEMPORARY TABLESPACE TEMP QUOTA 0 ON DATA;
UNDEFINE clave_user2

CREATE ROLE PRY2205_ROL_D;
CREATE ROLE PRY2205_ROL_P;

GRANT CREATE SESSION TO PRY2205_USER1, PRY2205_USER2;
GRANT CREATE TABLE, CREATE VIEW, CREATE SYNONYM, CREATE PUBLIC SYNONYM TO PRY2205_ROL_D;
GRANT CREATE SEQUENCE, CREATE PROCEDURE, CREATE ROLE TO PRY2205_ROL_P;
GRANT PRY2205_ROL_D TO PRY2205_USER1;
GRANT PRY2205_ROL_P TO PRY2205_USER2;


WHENEVER SQLERROR EXIT FAILURE ROLLBACK
BEGIN
    IF USER <> 'PRY2205_USER1' THEN
        RAISE_APPLICATION_ERROR(-20001, 'Abre este bloque en PRY2205_USER1.');
    END IF;
END;
/

ALTER SESSION SET NLS_DATE_FORMAT = 'DD/MM/YYYY';
SET DEFINE ON
ACCEPT ruta_esquema CHAR PROMPT 'Ruta completa del SQL CreaEsquemaPoblado de la semana 8: '
WHENEVER SQLERROR CONTINUE NONE
@"&ruta_esquema"
UNDEFINE ruta_esquema
WHENEVER SQLERROR EXIT FAILURE ROLLBACK

SELECT COUNT(*) AS prestamos_cargados FROM prestamo;

CREATE PUBLIC SYNONYM s8_prestamos FOR PRY2205_USER1.prestamo;
CREATE PUBLIC SYNONYM s8_libros FOR PRY2205_USER1.libro;
CREATE PUBLIC SYNONYM s8_alumnos FOR PRY2205_USER1.alumno;
CREATE PUBLIC SYNONYM s8_carreras FOR PRY2205_USER1.carrera;
CREATE PUBLIC SYNONYM s8_tramos_multa FOR PRY2205_USER1.valor_multa_prestamo;
CREATE PUBLIC SYNONYM s8_rebajas FOR PRY2205_USER1.rebaja_multa;
CREATE PUBLIC SYNONYM s8_detalle FOR PRY2205_USER1.detalle_prestamo_mensual;

CREATE SYNONYM s8_matricula FOR PRY2205_USER1.alumno;

GRANT SELECT ON prestamo TO PRY2205_ROL_P;
GRANT SELECT ON libro TO PRY2205_ROL_P;
GRANT SELECT ON alumno TO PRY2205_ROL_P;
GRANT SELECT ON carrera TO PRY2205_ROL_P;
GRANT SELECT ON valor_multa_prestamo TO PRY2205_ROL_P;
GRANT SELECT ON rebaja_multa TO PRY2205_ROL_P;
GRANT SELECT, INSERT, DELETE ON detalle_prestamo_mensual TO PRY2205_ROL_P;


WHENEVER SQLERROR EXIT FAILURE ROLLBACK
BEGIN
    IF USER <> 'PRY2205_USER2' THEN
        RAISE_APPLICATION_ERROR(-20002, 'Abre este bloque en PRY2205_USER2.');
    END IF;
END;
/

CREATE SEQUENCE seq_det_prestamo_mensual START WITH 1 INCREMENT BY 1 NOCYCLE;


WHENEVER SQLERROR EXIT FAILURE ROLLBACK
DECLARE
    mes_proceso DATE := TRUNC(SYSDATE, 'MM');
BEGIN
    IF USER <> 'PRY2205_USER2' THEN
        RAISE_APPLICATION_ERROR(-20002, 'Abre este bloque en PRY2205_USER2.');
    END IF;

    DELETE FROM s8_detalle
    WHERE fecha_proceso = TO_CHAR(mes_proceso, 'MM/YYYY');

    INSERT INTO s8_detalle
        (correlativo, fecha_proceso, prestamoid, libro, ejemplarid,
         alumno, carrera, dias_atraso_devolucion, valor_multa)
    SELECT seq_det_prestamo_mensual.NEXTVAL AS correlativo,
           TO_CHAR(mes_proceso, 'MM/YYYY') AS fecha_proceso,
           datos.prestamoid, datos.libro, datos.ejemplarid,
           datos.alumno, datos.carrera, datos.dias_atraso AS dias_atraso_devolucion,
           ROUND(NVL((
               SELECT MIN(m.valor_multa)
               FROM s8_tramos_multa m
               WHERE datos.dias_atraso BETWEEN m.cant_dias_ini AND m.cant_dias_ter
           ), 0) * (100 - datos.rebaja) / 100) AS valor_multa
    FROM (
        SELECT p.prestamoid, l.nombre_libro AS libro, p.ejemplarid,
               TRIM(a.nombre || ' ' || a.apaterno || ' ' || a.amaterno) AS alumno,
               c.descripcion AS carrera,
               GREATEST(NVL(TRUNC(p.fecha_entrega) - TRUNC(p.fecha_termino), 0), 0) AS dias_atraso,
               NVL(r.porc_rebaja_multa, 0) AS rebaja
        FROM s8_prestamos p
        JOIN s8_libros l ON l.libroid = p.libroid
        JOIN s8_alumnos a ON a.alumnoid = p.alumnoid
        JOIN s8_carreras c ON c.carreraid = a.carreraid
        LEFT JOIN s8_rebajas r ON r.carreraid = c.carreraid
        WHERE p.fecha_inicio >= ADD_MONTHS(mes_proceso, -12)
          AND p.fecha_inicio < ADD_MONTHS(mes_proceso, -11)
    ) datos;
END;
/
COMMIT;

SELECT correlativo, fecha_proceso, prestamoid, libro, ejemplarid,
       alumno, carrera, dias_atraso_devolucion, valor_multa
FROM s8_detalle
WHERE fecha_proceso = TO_CHAR(SYSDATE, 'MM/YYYY')
ORDER BY correlativo;


WHENEVER SQLERROR EXIT FAILURE ROLLBACK
CREATE OR REPLACE VIEW vw_resumen_prestamo_mensual AS
SELECT ROW_NUMBER() OVER (PARTITION BY d.fecha_proceso ORDER BY d.carrera) AS correlativo,
       d.fecha_proceso AS fecha_proceso,
       d.carrera AS carrera,
       matricula.total_alumnos AS total_alumnos_carrera,
       COUNT(DISTINCT p.alumnoid) AS total_alumnos_solicita_libro,
       COUNT(CASE WHEN p.fecha_entrega IS NOT NULL AND d.dias_atraso_devolucion = 0
                  THEN 1 END) AS total_devol_en_plazo,
       COUNT(CASE WHEN p.fecha_entrega IS NOT NULL AND d.dias_atraso_devolucion > 0
                  THEN 1 END) AS total_devol_fuera_plazo,
       SUM(d.valor_multa) AS valor_total_multa
FROM s8_detalle d
JOIN s8_prestamos p ON p.prestamoid = d.prestamoid
JOIN (
    SELECT c.descripcion AS carrera, COUNT(a.alumnoid) AS total_alumnos
    FROM s8_carreras c
    JOIN s8_matricula a ON a.carreraid = c.carreraid
    GROUP BY c.descripcion
) matricula ON matricula.carrera = d.carrera
GROUP BY d.fecha_proceso, d.carrera, matricula.total_alumnos
WITH READ ONLY;

EXEC DBMS_STATS.GATHER_TABLE_STATS(USER, 'DETALLE_PRESTAMO_MENSUAL');

PROMPT Plan antes de crear los indices
EXPLAIN PLAN SET STATEMENT_ID = 'S8_ANTES' FOR
SELECT * FROM vw_resumen_prestamo_mensual
WHERE fecha_proceso = TO_CHAR(SYSDATE, 'MM/YYYY')
ORDER BY carrera;

SELECT plan_table_output
FROM TABLE(DBMS_XPLAN.DISPLAY('PLAN_TABLE', 'S8_ANTES', 'TYPICAL'));

CREATE UNIQUE INDEX idx_s8_detalle_periodo
    ON detalle_prestamo_mensual (fecha_proceso, prestamoid);

CREATE INDEX idx_s8_alumno_carrera
    ON alumno (carreraid, alumnoid);

PROMPT Plan despues de crear los indices
EXPLAIN PLAN SET STATEMENT_ID = 'S8_DESPUES' FOR
SELECT * FROM vw_resumen_prestamo_mensual
WHERE fecha_proceso = TO_CHAR(SYSDATE, 'MM/YYYY')
ORDER BY carrera;

SELECT plan_table_output
FROM TABLE(DBMS_XPLAN.DISPLAY('PLAN_TABLE', 'S8_DESPUES', 'TYPICAL'));

SELECT * FROM vw_resumen_prestamo_mensual
WHERE fecha_proceso = TO_CHAR(SYSDATE, 'MM/YYYY')
ORDER BY carrera;
