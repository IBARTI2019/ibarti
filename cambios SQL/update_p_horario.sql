-- Actualización de p_horario para admitir horas_trabajo y tipo_hora_extra
DROP PROCEDURE IF EXISTS p_horario;

DELIMITER $$

CREATE PROCEDURE `p_horario`(
    metodo VARCHAR(12),
    cod VARCHAR(12),
    nomb VARCHAR(120),
    concepto VARCHAR(12),  
    h_entrada VARCHAR(12),
    h_salida VARCHAR(12),
    inic_m_entrada VARCHAR(12),
    fin_m_entrada VARCHAR(12), 
    inic_m_salida VARCHAR(12),
    fin_m_salida VARCHAR(12),
    dia_trab VARCHAR(12),
    minuto_trab VARCHAR(12), 
    usuario VARCHAR(12),
    act VARCHAR(1),
    horas_trab VARCHAR(10),
    tipo_he VARCHAR(10)
)
READS SQL DATA
COMMENT 'Inserta o actualiza en la tabla horarios con horas_trabajo y tipo_hora_extra'
BEGIN
    DECLARE v_ht DECIMAL(4,2) DEFAULT 0.00;
    DECLARE v_the VARCHAR(10) DEFAULT 'DIURNO';

    IF horas_trab IS NOT NULL AND horas_trab <> '' THEN
        SET v_ht = CAST(horas_trab AS DECIMAL(4,2));
    ELSE
        SET v_ht = ROUND(CAST(IFNULL(minuto_trab, '0') AS DECIMAL(6,2)) / 60, 2);
    END IF;

    IF tipo_he IS NOT NULL AND tipo_he <> '' THEN
        SET v_the = tipo_he;
    END IF;

    IF (metodo = 'agregar') THEN

        INSERT INTO horarios (
            codigo, nombre, cod_concepto, hora_entrada, 
            hora_salida, inicio_marc_entrada, fin_marc_entrada, inicio_marc_salida,
            fin_marc_salida, dia_trabajo, minutos_trabajo, horas_trabajo, tipo_hora_extra,
            cod_us_ing, fec_us_ing, cod_us_mod, fec_us_mod,
            `status`
        ) VALUES (
            cod, nomb, concepto, h_entrada,
            h_salida, inic_m_entrada, fin_m_entrada, inic_m_salida,
            fin_m_salida, dia_trab, minuto_trab, v_ht, v_the,
            usuario, CURDATE(), usuario, CURDATE(), 
            act
        );

    ELSEIF (metodo = 'modificar') THEN

        UPDATE horarios SET   
            cod_concepto     = concepto,
            nombre           = nomb,            hora_entrada        = h_entrada,
            hora_salida      = h_salida,        inicio_marc_entrada = inic_m_entrada,
            fin_marc_entrada = fin_m_entrada,   inicio_marc_salida  = inic_m_salida,
            fin_marc_salida  = fin_m_salida,    dia_trabajo         = dia_trab,
            minutos_trabajo  = minuto_trab,     horas_trabajo       = v_ht,
            tipo_hora_extra  = v_the,
            cod_us_mod       = usuario,         fec_us_mod          = CURDATE(),
            `status`         = act
        WHERE codigo = cod;

    END IF;
END$$

DELIMITER ;
