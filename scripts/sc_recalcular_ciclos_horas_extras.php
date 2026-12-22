<?php
/**
 * Script de Inicializacion Unica de Ciclos de Asistencia y Horas Extras
 * Se ejecuta UNA sola vez al poner en marcha el calculo automatico.
 *
 * Regla de inicializacion de fec_inicio_ciclo:
 *   - Si fec_ingreso <= fecha de la primera apertura abierta (contrato/rol):
 *       Se asigna fec_inicio_ciclo = fecha de la primera apertura abierta.
 *       (Asi no se calculan ciclos sobre fechas historicas ya cerradas/pagadas).
 *   - Si fec_ingreso > fecha de la primera apertura abierta:
 *       Si ya tiene asistencia abierta, se asigna la fecha de su primera asistencia.
 *       Si NO tiene asistencia aun, se deja en NULL para que se asigne automaticamente
 *       cuando se le registre su primera asistencia.
 *
 * Solo recalcula/actualiza asistencias en aperturas ABIERTAS (status <> 'F').
 * Nunca modifica asistencias cerradas.
 *
 * Uso CLI:
 *   php.exe scripts/sc_recalcular_ciclos_horas_extras.php [AUTO|YYYY-MM-DD] [ALL|cod_ficha] [ALL|cod_contracto]
 *   Ejemplos:
 *     php.exe scripts/sc_recalcular_ciclos_horas_extras.php 2026-11-23 ALL 04
 *     php.exe scripts/sc_recalcular_ciclos_horas_extras.php 2026-11-16 ALL 01,02
 *
 * Uso Web:
 *   scripts/sc_recalcular_ciclos_horas_extras.php?fecha_corte=2026-11-23&contrato=04
 *   scripts/sc_recalcular_ciclos_horas_extras.php?fecha_corte=2026-11-16&contrato=01,02
 */
define("SPECIALCONSTANT", true);
if (php_sapi_name() !== 'cli') {
    @session_start();
}

$base_dir = dirname(__FILE__) . '/..';
require_once($base_dir . '/funciones/funciones.php');
require_once($base_dir . '/autentificacion/aut_config.inc.php');
require_once($base_dir . '/' . class_bdI);

$bd = new DataBase();

$is_cli = (php_sapi_name() === 'cli');

function out($msg) {
    global $is_cli;
    if ($is_cli) {
        echo $msg . "\n";
    } else {
        echo nl2br(htmlspecialchars($msg)) . "<br/>";
        @flush();
    }
}

out("=================================================================");
out("INICIALIZACION UNICA DE CICLOS DE ASISTENCIA Y HORAS EXTRAS");
out("=================================================================");

// 1. Obtener configuracion de control
$sql_ctrl = "SELECT IFNULL(calc_he_auto, 'S') AS calc_auto,
                    IFNULL(dias_ciclo_he, 56) AS dias_ciclo,
                    IFNULL(max_horas_ciclo, 320.00) AS max_horas,
                    ficha_activo
               FROM control LIMIT 1";
$query_ctrl = $bd->consultar($sql_ctrl);
$ctrl = $bd->obtener_fila($query_ctrl, 0);

$dias_ciclo   = (int)$ctrl['dias_ciclo'];
$max_horas    = (float)$ctrl['max_horas'];
$ficha_activo = $ctrl['ficha_activo'];

out("Configuracion: Ciclo de {$dias_ciclo} dias | Limite de horas normales: {$max_horas} hrs.");

// Parametros opcionales: fecha_corte (manual YYYY-MM-DD o AUTO), cod_ficha y cod_contracto (uno o varios separados por coma)
$fecha_corte_manual = "";
$filtro_ficha = "";
$filtro_contrato = "";

if ($is_cli) {
    if (isset($argv[1]) && !empty($argv[1]) && strtoupper($argv[1]) !== 'ALL' && strtoupper($argv[1]) !== 'AUTO') {
        $fecha_corte_manual = trim($argv[1]);
    }
    if (isset($argv[2]) && !empty($argv[2]) && strtoupper($argv[2]) !== 'ALL') {
        $filtro_ficha = trim($argv[2]);
    }
    if (isset($argv[3]) && !empty($argv[3]) && strtoupper($argv[3]) !== 'ALL') {
        $filtro_contrato = trim($argv[3]);
    }
} else {
    if (isset($_GET['fecha_corte']) && !empty($_GET['fecha_corte']) && strtoupper($_GET['fecha_corte']) !== 'ALL' && strtoupper($_GET['fecha_corte']) !== 'AUTO') {
        $fecha_corte_manual = trim($_GET['fecha_corte']);
    }
    if (isset($_GET['ficha']) && !empty($_GET['ficha']) && strtoupper($_GET['ficha']) !== 'ALL') {
        $filtro_ficha = trim($_GET['ficha']);
    }
    if (isset($_GET['contrato']) && !empty($_GET['contrato']) && strtoupper($_GET['contrato']) !== 'ALL') {
        $filtro_contrato = trim($_GET['contrato']);
    }
}

if (!empty($fecha_corte_manual)) {
    if (!preg_match('/^\d{4}-\d{2}-\d{2}$/', $fecha_corte_manual)) {
        out("ERROR: Formato de fecha de corte invalido ('{$fecha_corte_manual}'). Use YYYY-MM-DD (ej. 2026-09-16).");
        exit(1);
    }
    out("Modo Fecha de Corte Manual: {$fecha_corte_manual}");
} else {
    out("Modo Fecha de Corte Automatica: Primera apertura abierta por contrato/rol.");
}

if (!empty($filtro_ficha)) {
    out("Filtro ficha: {$filtro_ficha}");
}
if (!empty($filtro_contrato)) {
    out("Filtro contrato(s): {$filtro_contrato}");
}

// 2. Cargar catalogo de conceptos y saber cuales computan
$conceptos_map = array();
$sql_c = "SELECT c.codigo, c.cod_horario, IFNULL(h.horas_trabajo, 0.00) AS horas_trabajo,
                 IFNULL(h.tipo_hora_extra, 'DIURNO') AS tipo_hora_extra,
                 IF(cc.cod_concepto IS NOT NULL, 1, 0) AS computa
            FROM conceptos c
            LEFT JOIN horarios h ON c.cod_horario = h.codigo
            LEFT JOIN control_conceptos_he cc ON c.codigo = cc.cod_concepto";
try {
    $query_c = $bd->consultar($sql_c);
    while ($c = $bd->obtener_fila($query_c)) {
        $conceptos_map[$c['codigo']] = array(
            'horas'   => (float)$c['horas_trabajo'],
            'tipo_he' => $c['tipo_hora_extra'],
            'computa' => ($c['computa'] == 1 && (float)$c['horas_trabajo'] > 0)
        );
    }
} catch (Exception $e) {
    out("Error cargando conceptos: " . $e->getMessage());
    exit(1);
}

// 3. Obtener la fecha de la primera apertura ABIERTA por (contrato, rol) y fallback por contrato
$aperturas_abiertas_rol = array();
$aperturas_abiertas_cont = array();

$sql_ap = "SELECT ac.cod_contracto, ac.cod_rol, MIN(ap.fec_diaria) AS min_fec_abierta
             FROM asistencia_cierre ac
             INNER JOIN asistencia_apertura ap ON ac.cod_as_apertura = ap.codigo
            WHERE ac.status <> 'F'
            GROUP BY ac.cod_contracto, ac.cod_rol";
$q_ap = $bd->consultar($sql_ap);
while ($ap = $bd->obtener_fila($q_ap, 0)) {
    $k_rol = $ap['cod_contracto'] . '|' . $ap['cod_rol'];
    $aperturas_abiertas_rol[$k_rol] = $ap['min_fec_abierta'];
    if (!isset($aperturas_abiertas_cont[$ap['cod_contracto']]) || $ap['min_fec_abierta'] < $aperturas_abiertas_cont[$ap['cod_contracto']]) {
        $aperturas_abiertas_cont[$ap['cod_contracto']] = $ap['min_fec_abierta'];
    }
}

// 4. Obtener lista de fichas activas (o la ficha filtrada)
$sql_fichas = "SELECT f.cod_ficha, f.fec_ingreso, f.fec_inicio_ciclo, f.cod_contracto,
                      tr.cod_rol, CONCAT(f.apellidos, ' ', f.nombres) AS trabajador
                 FROM ficha f
                 LEFT JOIN trab_roles tr ON f.cod_ficha = tr.cod_ficha
                WHERE 1 = 1 ";
if (!empty($filtro_ficha)) {
    $sql_fichas .= " AND f.cod_ficha = '{$filtro_ficha}' ";
} else {
    $sql_fichas .= " AND f.cod_ficha_status = '{$ficha_activo}' ";
}
if (!empty($filtro_contrato)) {
    $contratos_arr = explode(',', $filtro_contrato);
    $contratos_in = array();
    foreach ($contratos_arr as $ct) {
        $ct_clean = preg_replace('/[^a-zA-Z0-9_-]/', '', trim($ct));
        if ($ct_clean !== '') {
            $contratos_in[] = "'{$ct_clean}'";
        }
    }
    if (!empty($contratos_in)) {
        $sql_fichas .= " AND f.cod_contracto IN (" . implode(',', $contratos_in) . ") ";
    }
}
$sql_fichas .= " ORDER BY f.cod_ficha ASC";

$query_fichas = $bd->consultar($sql_fichas);
$total_fichas = 0;
$total_asignadas_apertura = 0;
$total_asignadas_primera_asist = 0;
$total_dejadas_null = 0;
$total_asistencias_recalculadas = 0;
$total_he_generadas = 0;

while ($f = $bd->obtener_fila($query_fichas, 0)) {
    $cod_ficha     = $f['cod_ficha'];
    $nombre        = $f['trabajador'];
    $fec_ingreso   = $f['fec_ingreso'];
    $cod_contracto = $f['cod_contracto'];
    $cod_rol       = $f['cod_rol'];
    $total_fichas++;

    // Determinar la fecha de corte a aplicar para este trabajador
    $fec_corte = "";
    if (!empty($fecha_corte_manual)) {
        $fec_corte = $fecha_corte_manual;
    } else {
        $k_rol = $cod_contracto . '|' . $cod_rol;
        if (isset($aperturas_abiertas_rol[$k_rol])) {
            $fec_corte = $aperturas_abiertas_rol[$k_rol];
        } elseif (isset($aperturas_abiertas_cont[$cod_contracto])) {
            $fec_corte = $aperturas_abiertas_cont[$cod_contracto];
        }
    }

    if (empty($fec_corte)) {
        // No existe apertura abierta para este contrato/rol -> dejar en NULL
        $bd->consultar("UPDATE ficha SET fec_inicio_ciclo = NULL WHERE cod_ficha = '{$cod_ficha}'");
        $total_dejadas_null++;
        if (!empty($filtro_ficha)) {
            out("Trabajador: {$cod_ficha} - {$nombre} | Sin fecha de corte / apertura abierta -> fec_inicio_ciclo = NULL");
        }
        continue;
    }

    $fec_inicio_ciclo = null;

    if (!empty($fec_ingreso) && $fec_ingreso != '0000-00-00' && $fec_ingreso <= $fec_corte) {
        // Trabajador ya existente antes o el mismo dia de la fecha de corte:
        // Inicia su ciclo en la fecha de corte (incluye dias cerrados desde el corte si los hay, sin modificarlos)
        $fec_inicio_ciclo = $fec_corte;
        $bd->consultar("UPDATE ficha SET fec_inicio_ciclo = '{$fec_inicio_ciclo}' WHERE cod_ficha = '{$cod_ficha}'");
        $total_asignadas_apertura++;
    } else {
        // Fecha de ingreso mayor a la fecha de corte: verificar si ya tiene alguna asistencia desde la fecha de corte
        $sql_primera = "SELECT MIN(ap.fec_diaria) AS primera_fecha
                          FROM asistencia a
                          INNER JOIN asistencia_apertura ap ON a.cod_as_apertura = ap.codigo
                         WHERE a.cod_ficha = '{$cod_ficha}'
                           AND ap.fec_diaria >= '{$fec_corte}'";
        $q_primera = $bd->consultar($sql_primera);
        $r_primera = $bd->obtener_fila($q_primera, 0);

        if (!empty($r_primera['primera_fecha'])) {
            $fec_inicio_ciclo = $r_primera['primera_fecha'];
            $bd->consultar("UPDATE ficha SET fec_inicio_ciclo = '{$fec_inicio_ciclo}' WHERE cod_ficha = '{$cod_ficha}'");
            $total_asignadas_primera_asist++;
        } else {
            // No tiene asistencias aun -> dejar en NULL para que se asigne al registrar su primera asistencia
            $bd->consultar("UPDATE ficha SET fec_inicio_ciclo = NULL WHERE cod_ficha = '{$cod_ficha}'");
            $total_dejadas_null++;
            if (!empty($filtro_ficha)) {
                out("Trabajador: {$cod_ficha} - {$nombre} | Ingreso: {$fec_ingreso} > Fecha Corte ({$fec_corte}) y sin asistencias -> fec_inicio_ciclo = NULL");
            }
            continue;
        }
    }

    // 5. Acumular desde fec_inicio_ciclo (leyendo cerradas sin tocarlas) y recalcular unicamente aperturas ABIERTAS
    $sql_asist = "SELECT a.cod_as_apertura, a.cod_ficha, a.cod_ubicacion, a.cod_concepto,
                         a.hora_extra, a.hora_extra_n, ap.fec_diaria, c.cod_horario,
                         IFNULL(ac.status, 'T') AS cierre_status
                    FROM asistencia a
                    INNER JOIN asistencia_apertura ap ON a.cod_as_apertura = ap.codigo
                    INNER JOIN conceptos c ON a.cod_concepto = c.codigo
                    INNER JOIN ficha f ON a.cod_ficha = f.cod_ficha
                    LEFT JOIN trab_roles tr ON a.cod_ficha = tr.cod_ficha
                    LEFT JOIN asistencia_cierre ac ON a.cod_as_apertura = ac.cod_as_apertura AND f.cod_contracto = ac.cod_contracto AND tr.cod_rol = ac.cod_rol
                   WHERE a.cod_ficha = '{$cod_ficha}'
                     AND ap.fec_diaria >= '{$fec_inicio_ciclo}'
                   ORDER BY ap.fec_diaria ASC, a.cod_as_apertura ASC";

    $q_asist = $bd->consultar($sql_asist);

    $ciclo_actual = 0;
    $acumulado_normal = 0.00;
    $he_trabajador = 0.00;
    $he_ciclo_actual = 0.00;
    $asist_ciclo_actual = 0;

    while ($as = $bd->obtener_fila($q_asist, 0)) {
        $fec_diaria = $as['fec_diaria'];
        $is_cerrada = ($as['cierre_status'] === 'F');

        $dias_dif = (int)((strtotime($fec_diaria) - strtotime($fec_inicio_ciclo)) / 86400);
        if ($dias_dif < 0) {
            continue;
        }
        $num_ciclo = (int)floor($dias_dif / $dias_ciclo);

        if ($num_ciclo !== $ciclo_actual) {
            $ciclo_actual = $num_ciclo;
            $acumulado_normal = 0.00;
            $he_ciclo_actual = 0.00;
            $asist_ciclo_actual = 0;
        }
        $asist_ciclo_actual++;

        $cod_conc = $as['cod_concepto'];
        $computa = isset($conceptos_map[$cod_conc]) && $conceptos_map[$cod_conc]['computa'];
        $horas_jornada = $computa ? $conceptos_map[$cod_conc]['horas'] : 0.00;
        $tipo_he = isset($conceptos_map[$cod_conc]) ? $conceptos_map[$cod_conc]['tipo_he'] : 'DIURNO';

        if ($is_cerrada) {
            // Asistencia CERRADA: nunca se modifica, solo acumula horas de jornada
            if ($computa && $horas_jornada > 0) {
                $acumulado_normal = min($max_horas, $acumulado_normal + $horas_jornada);
            }
            $he_trabajador += ((float)$as['hora_extra'] + (float)$as['hora_extra_n']);
            $he_ciclo_actual += ((float)$as['hora_extra'] + (float)$as['hora_extra_n']);
            continue;
        }

        // Asistencia ABIERTA: calcular y actualizar si difiere
        $he_nueva = 0.00;
        if ($computa && $horas_jornada > 0) {
            if ($acumulado_normal >= $max_horas) {
                $he_nueva = $horas_jornada;
            } elseif (($acumulado_normal + $horas_jornada) > $max_horas) {
                $he_nueva = ($acumulado_normal + $horas_jornada) - $max_horas;
                $acumulado_normal = $max_horas;
            } else {
                $acumulado_normal += $horas_jornada;
                $he_nueva = 0.00;
            }
        }

        $he_d_nueva = ($tipo_he === 'NOCTURNO') ? 0.00 : $he_nueva;
        $he_n_nueva = ($tipo_he === 'NOCTURNO') ? $he_nueva : 0.00;

        if ((float)$as['hora_extra'] != $he_d_nueva || (float)$as['hora_extra_n'] != $he_n_nueva) {
            $sql_upd = "UPDATE asistencia
                           SET hora_extra = '{$he_d_nueva}',
                               hora_extra_n = '{$he_n_nueva}'
                         WHERE cod_as_apertura = '{$as['cod_as_apertura']}'
                           AND cod_ficha = '{$as['cod_ficha']}'
                           AND cod_ubicacion = '{$as['cod_ubicacion']}'
                           AND cod_concepto = '{$as['cod_concepto']}'";
            $bd->consultar($sql_upd);
            $total_asistencias_recalculadas++;
        }

        $he_trabajador += $he_nueva;
        $he_ciclo_actual += $he_nueva;
    }

    $total_he_generadas += $he_trabajador;

    if (!empty($filtro_ficha)) {
        $ciclo_dias_ini = $ciclo_actual * $dias_ciclo;
        $ciclo_dias_fin = ($ciclo_actual + 1) * $dias_ciclo - 1;
        $fec_ciclo_actual_ini = date('Y-m-d', strtotime("{$fec_inicio_ciclo} + {$ciclo_dias_ini} days"));
        $fec_ciclo_actual_fin = date('Y-m-d', strtotime("{$fec_inicio_ciclo} + {$ciclo_dias_fin} days"));
        $horas_faltantes = max(0, $max_horas - $acumulado_normal);

        out("-----------------------------------------------------------------");
        out("Trabajador: {$cod_ficha} - {$nombre}");
        out("  - Fecha Ingreso: {$fec_ingreso} | Fecha de Corte Aplicada: {$fec_corte}");
        out("  - fec_inicio_ciclo Asignada: {$fec_inicio_ciclo}");
        out("  [Estado del Ciclo Actual]");
        out("    - Periodo del Ciclo: {$fec_ciclo_actual_ini} al {$fec_ciclo_actual_fin} ({$dias_ciclo} dias)");
        out("    - Asistencias registradas en ciclo: {$asist_ciclo_actual}");
        out("    - Horas Normales Acumuladas: {$acumulado_normal} / {$max_horas} hrs");
        out("    - Horas Extras Generadas en este Ciclo: {$he_ciclo_actual} hrs");
        out("    - Horas que le Faltan para Superar Umbral: {$horas_faltantes} hrs");
    }
}

out("=================================================================");
out("RESUMEN DE INICIALIZACION:");
out("Total Fichas Procesadas: {$total_fichas}");
out("  - Asignadas a Fecha de Corte (fec_ingreso <= corte): {$total_asignadas_apertura}");
out("  - Asignadas a Primera Asistencia >= Corte (fec_ingreso > corte): {$total_asignadas_primera_asist}");
out("  - Dejadas en NULL (nuevos sin asistencia o sin corte): {$total_dejadas_null}");
out("Total Asistencias Abiertas Recalculadas: {$total_asistencias_recalculadas}");
out("Total Horas Extras Calculadas (Desde Fecha de Corte): {$total_he_generadas} hrs.");
out("=================================================================");
