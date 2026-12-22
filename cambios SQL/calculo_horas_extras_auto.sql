-- Procedimiento para calcular horas extras de una asistencia individual basada en CONCEPTOS que computan
DROP PROCEDURE IF EXISTS p_calcular_horas_extras;

DELIMITER $$

CREATE PROCEDURE p_calcular_horas_extras(
    IN p_apertura VARCHAR(12),
    IN p_ficha VARCHAR(17),
    IN p_concepto VARCHAR(12),
    IN p_ubicacion VARCHAR(12),
    OUT p_hora_d DECIMAL(10,2),
    OUT p_hora_n DECIMAL(10,2)
)
proc: BEGIN
    DECLARE v_calc_auto VARCHAR(1);
    DECLARE v_dias_ciclo INT DEFAULT 56;
    DECLARE v_max_horas DECIMAL(10,2) DEFAULT 320.00;
    DECLARE v_fec_diaria DATE;
    DECLARE v_fec_inicio_ciclo DATE;
    DECLARE v_dias_dif INT DEFAULT 0;
    DECLARE v_num_ciclo INT DEFAULT 0;
    DECLARE v_ciclo_inicio DATE;
    DECLARE v_ciclo_fin DATE;
    DECLARE v_horas_trabajo DECIMAL(4,2) DEFAULT 0.00;
    DECLARE v_tipo_he VARCHAR(10) DEFAULT 'DIURNO';
    DECLARE v_computa INT DEFAULT 0;
    DECLARE v_acumulado_previo DECIMAL(10,2) DEFAULT 0.00;
    DECLARE v_acumulado_mismo_dia DECIMAL(10,2) DEFAULT 0.00;
    DECLARE v_acumulado_total DECIMAL(10,2) DEFAULT 0.00;
    DECLARE v_he DECIMAL(10,2) DEFAULT 0.00;

    SET p_hora_d = 0.00;
    SET p_hora_n = 0.00;

    -- 1. Validar si el cálculo automático está activo en control
    SELECT IFNULL(calc_he_auto, 'S'), IFNULL(dias_ciclo_he, 56), IFNULL(max_horas_ciclo, 320.00)
      INTO v_calc_auto, v_dias_ciclo, v_max_horas
      FROM control LIMIT 1;

    IF v_calc_auto <> 'S' THEN
        LEAVE proc;
    END IF;

    -- 2. Obtener la fecha diaria de la apertura
    SELECT fec_diaria INTO v_fec_diaria FROM asistencia_apertura WHERE codigo = p_apertura LIMIT 1;
    IF v_fec_diaria IS NULL THEN
        LEAVE proc;
    END IF;

    -- 3. Obtener o fijar fec_inicio_ciclo de la ficha (solo si es NULL; una vez fijada nunca se sobreescribe)
    SELECT fec_inicio_ciclo INTO v_fec_inicio_ciclo FROM ficha WHERE cod_ficha = p_ficha LIMIT 1;
    IF v_fec_inicio_ciclo IS NULL OR v_fec_inicio_ciclo = '0000-00-00' THEN
        SET v_fec_inicio_ciclo = v_fec_diaria;
        UPDATE ficha SET fec_inicio_ciclo = v_fec_inicio_ciclo WHERE cod_ficha = p_ficha;
    END IF;

    -- 4. Calcular el rango de ciclo de 56 días
    SET v_dias_dif = DATEDIFF(v_fec_diaria, v_fec_inicio_ciclo);
    IF v_dias_dif < 0 THEN
        -- Fecha anterior al inicio del ciclo configurado; no altera fec_inicio_ciclo ni calcula HE
        LEAVE proc;
    END IF;

    SET v_num_ciclo = FLOOR(v_dias_dif / v_dias_ciclo);
    SET v_ciclo_inicio = DATE_ADD(v_fec_inicio_ciclo, INTERVAL (v_num_ciclo * v_dias_ciclo) DAY);
    SET v_ciclo_fin = DATE_ADD(v_fec_inicio_ciclo, INTERVAL ((v_num_ciclo + 1) * v_dias_ciclo - 1) DAY);

    -- 5. Verificar si el concepto a registrar corresponde a un concepto que computa horas
    SELECT COUNT(*) INTO v_computa FROM control_conceptos_he WHERE cod_concepto = p_concepto;

    IF v_computa = 0 THEN
        SET p_hora_d = 0.00;
        SET p_hora_n = 0.00;
        LEAVE proc;
    END IF;

    -- Obtener horas de trabajo y tipo de hora extra del horario asociado al concepto
    SELECT IFNULL(h.horas_trabajo, 0.00), IFNULL(h.tipo_hora_extra, 'DIURNO')
      INTO v_horas_trabajo, v_tipo_he
      FROM conceptos c
      LEFT JOIN horarios h ON c.cod_horario = h.codigo
     WHERE c.codigo = p_concepto LIMIT 1;

    IF v_horas_trabajo <= 0 THEN
        SET p_hora_d = 0.00;
        SET p_hora_n = 0.00;
        LEAVE proc;
    END IF;

    -- 6. Calcular horas normales ya acumuladas en el ciclo actual antes de esta apertura
    SELECT IFNULL(SUM(h.horas_trabajo), 0.00) INTO v_acumulado_previo
      FROM asistencia a
      INNER JOIN asistencia_apertura ap ON a.cod_as_apertura = ap.codigo
      INNER JOIN conceptos c ON a.cod_concepto = c.codigo
      INNER JOIN horarios h ON c.cod_horario = h.codigo
      INNER JOIN control_conceptos_he cc ON a.cod_concepto = cc.cod_concepto
     WHERE a.cod_ficha = p_ficha
       AND ap.fec_diaria >= v_ciclo_inicio
       AND ap.fec_diaria < v_fec_diaria;

    -- Asistencias de la misma fecha/apertura que computan
    SELECT IFNULL(SUM(h.horas_trabajo), 0.00) INTO v_acumulado_mismo_dia
      FROM asistencia a
      INNER JOIN conceptos c ON a.cod_concepto = c.codigo
      INNER JOIN horarios h ON c.cod_horario = h.codigo
      INNER JOIN control_conceptos_he cc ON a.cod_concepto = cc.cod_concepto
     WHERE a.cod_ficha = p_ficha
       AND a.cod_as_apertura = p_apertura
       AND NOT (a.cod_ubicacion = p_ubicacion AND a.cod_concepto = p_concepto);

    SET v_acumulado_total = v_acumulado_previo + v_acumulado_mismo_dia;

    -- 7. Determinar las horas extras según el acumulado
    IF v_acumulado_total >= v_max_horas THEN
        -- Ya superó el límite previamente en el ciclo: toda la jornada pasa a horas extras
        SET v_he = v_horas_trabajo;
    ELSEIF (v_acumulado_total + v_horas_trabajo) > v_max_horas THEN
        -- Cruce del límite: las horas para alcanzar 320 son normales, el excedente son extras
        SET v_he = (v_acumulado_total + v_horas_trabajo) - v_max_horas;
    ELSE
        -- No ha alcanzado las 320 horas normales
        SET v_he = 0.00;
    END IF;

    -- 8. Asignar según tipo diurno o nocturno
    IF v_tipo_he = 'NOCTURNO' THEN
        SET p_hora_d = 0.00;
        SET p_hora_n = v_he;
    ELSE
        SET p_hora_d = v_he;
        SET p_hora_n = 0.00;
    END IF;

END proc$$

-- Procedimiento para recalcular horas extras de una apertura completa (usado en réplica)
DROP PROCEDURE IF EXISTS p_recalcular_apertura_he$$

CREATE PROCEDURE p_recalcular_apertura_he(IN p_apertura VARCHAR(12))
BEGIN
    DECLARE done INT DEFAULT FALSE;
    DECLARE v_ficha VARCHAR(17);
    DECLARE v_concepto VARCHAR(12);
    DECLARE v_ubicacion VARCHAR(12);
    DECLARE v_hd DECIMAL(10,2);
    DECLARE v_hn DECIMAL(10,2);

    DECLARE cur_asistencia CURSOR FOR
        SELECT cod_ficha, cod_concepto, cod_ubicacion
          FROM asistencia
         WHERE cod_as_apertura = p_apertura;

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET done = TRUE;

    OPEN cur_asistencia;

    read_loop: LOOP
        FETCH cur_asistencia INTO v_ficha, v_concepto, v_ubicacion;
        IF done THEN
            LEAVE read_loop;
        END IF;

        CALL p_calcular_horas_extras(p_apertura, v_ficha, v_concepto, v_ubicacion, v_hd, v_hn);

        UPDATE asistencia
           SET hora_extra = v_hd,
               hora_extra_n = v_hn
         WHERE cod_as_apertura = p_apertura
           AND cod_ficha = v_ficha
           AND cod_ubicacion = v_ubicacion
           AND cod_concepto = v_concepto;
    END LOOP;

    CLOSE cur_asistencia;
END$$

DELIMITER ;
