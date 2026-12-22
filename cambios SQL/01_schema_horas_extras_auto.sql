-- ============================================================================
-- SCRIPT 01: ESTRUCTURA Y CONFIGURACION INICIAL - HORAS EXTRAS AUTOMATICAS
-- Ejecutar ANTES de los procedimientos almacenados (p_horario, p_calcular_horas_extras, p_asistencia)
-- ============================================================================

-- 1. Columnas de configuracion en tabla control
--    calc_he_auto arranca en 'N' para desplegar sin afectar la operacion hasta ejecutar la inicializacion
ALTER TABLE control
    ADD COLUMN calc_he_auto VARCHAR(1) NOT NULL DEFAULT 'N' COMMENT 'Calculo automatico de horas extras (S/N)',
    ADD COLUMN dias_ciclo_he INT NOT NULL DEFAULT 56 COMMENT 'Cantidad de dias del ciclo (ej. 56 = 8 semanas)',
    ADD COLUMN max_horas_ciclo DECIMAL(10,2) NOT NULL DEFAULT 320.00 COMMENT 'Limite de horas normales por ciclo';

-- 2. Columnas en tabla horarios
ALTER TABLE horarios
    ADD COLUMN horas_trabajo DECIMAL(4,2) NOT NULL DEFAULT 0.00 COMMENT 'Horas efectivas de la jornada laboral',
    ADD COLUMN tipo_hora_extra VARCHAR(10) NOT NULL DEFAULT 'DIURNO' COMMENT 'Tipo de hora extra (DIURNO/NOCTURNO)';

-- 3. Columna fecha de inicio de ciclo en ficha (solo lectura / gestion automatica)
ALTER TABLE ficha
    ADD COLUMN fec_inicio_ciclo DATE NULL DEFAULT NULL COMMENT 'Fecha base ancla del ciclo de trabajo de 56 dias';

-- 4. Tabla de conceptos de asistencia que computan horas para el ciclo (colacion utf8_spanish_ci)
CREATE TABLE IF NOT EXISTS control_conceptos_he (
    cod_concepto VARCHAR(12) NOT NULL,
    PRIMARY KEY (cod_concepto)
) ENGINE=InnoDB DEFAULT CHARSET=utf8 COLLATE=utf8_spanish_ci;

-- 5. Valores iniciales recomendados para horarios existentes (ajustables desde el modulo Horarios)
UPDATE horarios SET horas_trabajo = 11.00, tipo_hora_extra = 'DIURNO'   WHERE codigo = '01';
UPDATE horarios SET horas_trabajo = 11.00, tipo_hora_extra = 'NOCTURNO' WHERE codigo = '02';
UPDATE horarios SET horas_trabajo = 24.00, tipo_hora_extra = 'DIURNO'   WHERE codigo = '03';
UPDATE horarios SET horas_trabajo = 24.00, tipo_hora_extra = 'NOCTURNO' WHERE codigo = '09';
UPDATE horarios SET horas_trabajo = 12.00, tipo_hora_extra = 'NOCTURNO' WHERE codigo = '10';
UPDATE horarios SET horas_trabajo = 12.00, tipo_hora_extra = 'DIURNO'   WHERE codigo = '11';

-- 6. Conceptos iniciales que computan horas (ajustables desde Control del Sistema -> Nomina)
INSERT IGNORE INTO control_conceptos_he (cod_concepto) VALUES ('X001'), ('X003');
