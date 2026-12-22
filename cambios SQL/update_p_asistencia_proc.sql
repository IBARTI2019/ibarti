-- Actualización de p_asistencia para cálculo automático de horas extras
DROP PROCEDURE IF EXISTS p_asistencia;

DELIMITER $$

CREATE PROCEDURE `p_asistencia`(
    metodo VARCHAR(12),
    apertura VARCHAR(12),
    ficha VARCHAR(17),
    cliente VARCHAR(12),
    ubicacion VARCHAR(12),
    ubicacion_old VARCHAR(12),
    concepto VARCHAR(12),
    concepto_old VARCHAR(12),
    clasif_asistencia VARCHAR(12),
    horasD VARCHAR(10),
    horasN VARCHAR(10),
    vales VARCHAR(11),
    fer VARCHAR(3),
    NL VARCHAR(3),
    usuario VARCHAR(12),
    cargo VARCHAR(11)
)
READS SQL DATA
COMMENT 'Agrega, modifica, actualiza o borra en la tabla asistencia con calculo automatico de HE'
BEGIN
    DECLARE Vfecha VARCHAR(12);
    DECLARE Vasistencia_cerrada INT(1);
    DECLARE v_hd_auto DECIMAL(10,2) DEFAULT 0.00;
    DECLARE v_hn_auto DECIMAL(10,2) DEFAULT 0.00;
    DECLARE v_calc_auto VARCHAR(1);

    -- 1. Verificar si la asistencia ya está cerrada ('F') para no alterar registros cerrados
    SELECT IF(ac.status = 'F', 1, 0) INTO Vasistencia_cerrada
      FROM asistencia_cierre ac
      INNER JOIN ficha f ON f.cod_ficha = ficha
      INNER JOIN trab_roles tr ON tr.cod_ficha = ficha
     WHERE ac.cod_as_apertura = apertura
       AND ac.cod_contracto = f.cod_contracto
       AND ac.cod_rol = tr.cod_rol
     LIMIT 1;

    -- 2. Si el cálculo automático está activo y la asistencia está abierta, calcular horas extras automáticamente
    SELECT IFNULL(calc_he_auto, 'S') INTO v_calc_auto FROM control LIMIT 1;
    IF (v_calc_auto = 'S' AND IFNULL(Vasistencia_cerrada, 0) = 0 AND (metodo = 'agregar' OR metodo = 'modificar')) THEN
        CALL p_calcular_horas_extras(apertura, ficha, concepto, ubicacion, v_hd_auto, v_hn_auto);
        SET horasD = CAST(v_hd_auto AS CHAR);
        SET horasN = CAST(v_hn_auto AS CHAR);
    END IF;

    IF (metodo = 'agregar') THEN

        INSERT INTO asistencia (cod_as_apertura, cod_ficha, cod_cliente, cod_ubicacion,
                                cod_concepto, cod_asistencia_clasif, hora_extra, hora_extra_n, vale,
                                feriado, no_laboral,
                                cod_us_ing, fec_us_ing, cod_us_mod, fec_us_mod, cod_cargo)
                        VALUES (apertura, ficha, cliente, ubicacion, 
                                concepto, clasif_asistencia, horasD, horasN, vales, 
                                fer, NL, 
                                usuario, CURRENT_DATE, usuario, CURRENT_DATE, cargo);

    ELSEIF (metodo = 'modificar') THEN
        IF EXISTS(SELECT cod_ficha FROM asistencia WHERE cod_as_apertura = apertura AND cod_ficha = ficha AND cod_ubicacion = ubicacion_old AND cod_concepto = concepto_old)
        THEN
            UPDATE asistencia SET       
                   cod_cliente   = cliente,
                   cod_ubicacion = ubicacion,  cod_concepto  = concepto,    
                   hora_extra    = horasD,     hora_extra_n  = horasN,      
                   vale          = vales,      feriado       = fer, 
                   no_laboral    = NL,         cod_asistencia_clasif = clasif_asistencia,
                   cod_us_mod    = usuario,     fec_us_mod = CURRENT_DATE,
                   cod_cargo = cargo
             WHERE cod_as_apertura = apertura
               AND cod_ficha = ficha
               AND cod_ubicacion = ubicacion_old
               AND cod_concepto = concepto_old;
        ELSE
            IF EXISTS(SELECT cod_ficha FROM asistencia WHERE cod_as_apertura = apertura AND cod_ficha = ficha AND cod_ubicacion = ubicacion AND cod_concepto = concepto)
            THEN
                UPDATE asistencia SET       
                       cod_cliente   = cliente,
                       cod_ubicacion = ubicacion,  cod_concepto  = concepto,    
                       hora_extra    = horasD,     hora_extra_n  = horasN,      
                       vale          = vales,      feriado       = fer, 
                       no_laboral    = NL,         cod_asistencia_clasif = clasif_asistencia,
                       cod_us_mod    = usuario,     fec_us_mod = CURRENT_DATE,
                       cod_cargo = cargo
                 WHERE cod_as_apertura = apertura
                   AND cod_ficha = ficha
                   AND cod_ubicacion = ubicacion
                   AND cod_concepto = concepto;
            ELSE
                INSERT INTO asistencia (cod_as_apertura, cod_ficha, cod_cliente, cod_ubicacion,
                                        cod_concepto, cod_asistencia_clasif, hora_extra, hora_extra_n, vale,
                                        feriado, no_laboral,
                                        cod_us_ing, fec_us_ing, cod_us_mod, fec_us_mod, cod_cargo)
                                VALUES (apertura, ficha, cliente, ubicacion, 
                                        concepto, clasif_asistencia, horasD, horasN, vales, 
                                        fer, NL, 
                                        usuario, CURRENT_DATE, usuario, CURRENT_DATE, cargo);
            END IF;
        END IF;

    ELSEIF (metodo = 'borrar') THEN
        DELETE FROM asistencia
         WHERE cod_as_apertura = apertura
           AND cod_ficha       = ficha
           AND cod_ubicacion   = ubicacion_old
           AND cod_concepto    = concepto_old;
    END IF;

    SELECT asistencia_apertura.fec_diaria,
           IF(asistencia_cierre.status = 'F', TRUE, FALSE)
      FROM asistencia_cierre, asistencia_apertura
     WHERE asistencia_apertura.codigo = asistencia_cierre.cod_as_apertura
       AND asistencia_apertura.cod_contracto = asistencia_cierre.cod_contracto
       AND asistencia_apertura.codigo = apertura 
     LIMIT 1 INTO Vfecha, Vasistencia_cerrada;

    IF (Vasistencia_cerrada = TRUE) THEN
        CALL p_semaforo(Vfecha);
    END IF;

END$$

-- Actualización de p_asistecia_proc para recalcular HE al replicar
DROP PROCEDURE IF EXISTS p_asistecia_proc;

CREATE PROCEDURE `p_asistecia_proc`(
    metodo VARCHAR(12),
    apertura VARCHAR(12),
    fec_D VARCHAR(12),
    rol VARCHAR(12), 
    contracto VARCHAR(12),
    usuario VARCHAR(12)
)
READS SQL DATA
COMMENT 'Cierra la asistencia y hace replica recalculando horas extras automaticas'
BEGIN
    DECLARE trab, trab_as, concepto_rep INT;
    DECLARE apertura_old VARCHAR(12);
    DECLARE v_calc_auto VARCHAR(1);

    IF (metodo = 'cerrar_as') THEN
        /* TRABAJADORES A REPORTAR */
        SELECT Count(trab_roles.cod_ficha) AS trabajadores INTO trab
          FROM trab_roles, ficha, control
         WHERE trab_roles.cod_ficha = ficha.cod_ficha   
           AND trab_roles.cod_rol = rol
           AND ficha.cod_contracto = contracto
           AND ficha.cod_ficha_status = control.ficha_activo
           AND fec_D >= ficha.fec_ingreso;

        /* TRABAJADORES REPORTADOS */
        SELECT COUNT(DISTINCT(asistencia.cod_ficha)) AS trab_reportados INTO trab_as
          FROM trab_roles, ficha, asistencia, asistencia_apertura, control
         WHERE trab_roles.cod_rol = rol
           AND trab_roles.cod_ficha = ficha.cod_ficha 
           AND ficha.cod_contracto = contracto
           AND asistencia.cod_as_apertura = apertura
           AND asistencia.cod_as_apertura = asistencia_apertura.codigo 
           AND asistencia.cod_ficha = trab_roles.cod_ficha
           AND asistencia.cod_concepto <> control.concepto_rep;

        /* REPLICA */
        SELECT COUNT(DISTINCT(asistencia.cod_ficha)) AS concepto_rep INTO concepto_rep
          FROM trab_roles, ficha, asistencia, asistencia_apertura, control
         WHERE trab_roles.cod_rol = rol
           AND trab_roles.cod_ficha = ficha.cod_ficha 
           AND ficha.cod_contracto = contracto
           AND asistencia.cod_as_apertura = apertura
           AND asistencia.cod_as_apertura = asistencia_apertura.codigo 
           AND asistencia.cod_ficha = trab_roles.cod_ficha
           AND asistencia.cod_concepto = control.concepto_rep;

        IF (concepto_rep = 0) THEN
            IF (trab = trab_as) THEN
                SELECT "SE CERRO CORRECTAMENTE LA ASISTENCIA" AS mensaje;

                UPDATE asistencia_cierre SET        
                       asistencia_cierre.`status` = 'F'
                 WHERE cod_as_apertura = apertura
                   AND cod_rol = rol
                   AND cod_contracto = contracto;
                CALL p_semaforo(fec_D);
            ELSE
                SELECT " HAY DIFERENCIA EN LA ASISTENCIA " AS mensaje;
            END IF;
        ELSE
            SELECT " HAY CONCEPTOS DE REPLICA ASISTENCIA NO CERRADA " AS mensaje;
        END IF;
        
    ELSEIF (metodo = 'replicar') THEN

        SELECT Count(asistencia.cod_ficha) AS trab_reportados INTO trab_as
          FROM trab_roles, ficha, asistencia, asistencia_apertura
         WHERE trab_roles.cod_rol = rol
           AND trab_roles.cod_ficha = ficha.cod_ficha 
           AND ficha.cod_contracto = contracto
           AND asistencia.cod_as_apertura = apertura 
           AND asistencia.cod_as_apertura = asistencia_apertura.codigo 
           AND asistencia.cod_ficha = trab_roles.cod_ficha; 

        IF (trab_as = 0) THEN
            SELECT "Debe Actulizar El Navegador Para Ver Los Registros Cargados" AS mensaje;

            SELECT Max(asistencia_cierre.cod_as_apertura) INTO apertura_old
              FROM asistencia_cierre 
             WHERE asistencia_cierre.cod_rol = rol  
               AND asistencia_cierre.cod_contracto = contracto
               AND asistencia_cierre.`status` = 'F';

            INSERT INTO asistencia (cod_as_apertura, cod_ficha, cod_cliente, cod_ubicacion,
                                    cod_concepto, hora_extra, vale,
                                    cod_us_ing, fec_us_ing, cod_us_mod, fec_us_mod)
                             SELECT apertura, asistencia.cod_ficha, asistencia.cod_cliente, asistencia.cod_ubicacion,
                                    control.concepto_rep, '0', '0',
                                    usuario, CURRENT_DATE, usuario, CURRENT_DATE
                               FROM asistencia, v_ficha, control
                              WHERE asistencia.cod_as_apertura = apertura_old 
                                AND asistencia.cod_ficha = v_ficha.cod_ficha 
                                AND v_ficha.cod_contracto = contracto 
                                AND v_ficha.cod_rol = rol
                                AND v_ficha.cod_ficha_status = control.ficha_activo
                           GROUP BY asistencia.cod_ficha;

            -- Recalcular horas extras automáticas para los registros replicados solo si el cálculo automático está activo
            SELECT IFNULL(calc_he_auto, 'S') INTO v_calc_auto FROM control LIMIT 1;
            IF (v_calc_auto = 'S') THEN
                CALL p_recalcular_apertura_he(apertura);
            END IF;
        ELSE
            SELECT "Existen Registros Para Esta Fecha Y No Se Puede Replicar" AS mensaje;
        END IF;

    END IF;
END$$

DELIMITER ;
