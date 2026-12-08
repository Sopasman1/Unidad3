#!/usr/bin/env bash
# ==============================================================================
# Script: alta_usuarios.sh
# Descripción: Creación automatizada de grupos departamentales, roles y cuentas
#              de usuario a partir de un archivo CSV en Ubuntu Server 24.04 LTS.
#              Configura directorio home, permisos seguros, contraseña temporal
#              con cambio obligatorio, políticas de caducidad, fecha de
#              expiración y membresía a grupos secundarios.
# Uso:         sudo ./alta_usuarios.sh [ruta_csv]
# Autor:       Unidad 3 - Gestión del Servidor (Tarea 3.1)
# ==============================================================================

set -euo pipefail

# --- Configuración general ---
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CSV_FILE="${1:-${SCRIPT_DIR}/usuarios.csv}"
LOG_FILE="/var/log/gestion_usuarios.log"

# Política estándar de contraseñas (días)
PASS_MAX_DAYS=90     # Caducidad máxima de contraseña
PASS_MIN_DAYS=7      # Días mínimos antes de poder cambiarla nuevamente
PASS_WARN_DAYS=14    # Días de aviso previo antes de expirar

# Definición del esquema de grupos: "nombre:GID"
GRUPOS_ESQUEMA=(
    "sistemas:2001"
    "finanzas:2002"
    "operaciones:2003"
    "auditores:2010"
    "soporte_remoto:2011"
    "respaldos:2012"
)

# --- Funciones auxiliares ---
log() {
    local nivel="$1"
    shift
    local mensaje="$*"
    local timestamp
    timestamp="$(date '+%Y-%m-%d %H:%M:%S')"
    echo "[${timestamp}] [${nivel}] ${mensaje}" | tee -a "${LOG_FILE}"
}

verificar_root() {
    if [[ "${EUID}" -ne 0 ]]; then
        echo "ERROR: Este script debe ejecutarse con privilegios de root (use sudo)." >&2
        exit 1
    fi
}

verificar_csv() {
    if [[ ! -f "${CSV_FILE}" ]]; then
        log "ERROR" "No se encontró el archivo CSV en: ${CSV_FILE}"
        exit 1
    fi
}

crear_grupos() {
    log "INFO" "=== Fase 1: Verificación y creación de grupos departamentales y roles ==="
    for entrada in "${GRUPOS_ESQUEMA[@]}"; do
        local grupo="${entrada%%:*}"
        local gid="${entrada##*:}"

        if getent group "${grupo}" >/dev/null 2>&1; then
            log "INFO" "El grupo '${grupo}' ya existe (GID actual: $(getent group "${grupo}" | cut -d: -f3))."
        else
            groupadd -g "${gid}" "${grupo}"
            log "OK" "Grupo '${grupo}' creado con GID ${gid}."
        fi
    done
}

# Limpia comillas dobles y retornos de carro (\r) en caso de archivos editados en Windows
limpiar_campo() {
    local valor="$1"
    valor="${valor//$'\r'/}"
    valor="${valor#\"}"
    valor="${valor%\"}"
    echo "${valor}"
}

procesar_usuarios() {
    log "INFO" "=== Fase 2: Procesamiento de altas desde ${CSV_FILE} ==="
    local linea_num=0
    local creados=0
    local actualizados=0

    # Lectura robusta de CSV (soporta grupos secundarios separados por coma entre comillas)
    while IFS= read -r linea || [[ -n "${linea}" ]]; do
        linea_num=$((linea_num + 1))
        linea="${linea//$'\r'/}"

        # Saltar encabezado y líneas vacías
        [[ "${linea_num}" -eq 1 ]] && continue
        [[ -z "${linea// }" ]] && continue

        # Parseo seguro con Python (disponible por defecto en Ubuntu Server) para respetar comillas CSV
        mapfile -t campos < <(python3 -c '
import csv, sys
row = next(csv.reader([sys.argv[1]]))
for col in row:
    print(col.strip())
' "${linea}")

        local usuario nombre_completo grupo_primario grupos_secundarios password_temp fecha_exp
        usuario="$(limpiar_campo "${campos[0]:-}")"
        nombre_completo="$(limpiar_campo "${campos[1]:-}")"
        grupo_primario="$(limpiar_campo "${campos[2]:-}")"
        grupos_secundarios="$(limpiar_campo "${campos[3]:-}")"
        password_temp="$(limpiar_campo "${campos[4]:-}")"
        fecha_exp="$(limpiar_campo "${campos[5]:-}")"

        if [[ -z "${usuario}" || -z "${grupo_primario}" || -z "${password_temp}" ]]; then
            log "WARN" "Línea ${linea_num} incompleta, se omite: ${linea}"
            continue
        fi

        # Validar existencia del grupo primario
        if ! getent group "${grupo_primario}" >/dev/null 2>&1; then
            groupadd "${grupo_primario}"
            log "INFO" "Grupo primario '${grupo_primario}' no estaba en el esquema; creado automáticamente."
        fi

        if id "${usuario}" >/dev/null 2>&1; then
            log "INFO" "El usuario '${usuario}' ya existe. Actualizando grupos y políticas de expiración..."
            usermod -c "${nombre_completo}" -g "${grupo_primario}" "${usuario}"
            actualizados=$((actualizados + 1))
        else
            # 1. Crear cuenta con home personalizado y shell bash
            useradd \
                --create-home \
                --home-dir "/home/${usuario}" \
                --shell /bin/bash \
                --comment "${nombre_completo}" \
                --gid "${grupo_primario}" \
                "${usuario}"

            # 2. Asegurar permisos restrictivos en el directorio home (solo propietario y grupo primario en lectura/ejecución)
            chmod 750 "/home/${usuario}"
            chown "${usuario}:${grupo_primario}" "/home/${usuario}"

            # 3. Asignar contraseña temporal
            echo "${usuario}:${password_temp}" | chpasswd

            # 4. Forzar cambio de contraseña en el primer inicio de sesión
            chage -d 0 "${usuario}"

            log "OK" "Usuario '${usuario}' (${nombre_completo}) creado en grupo primario '${grupo_primario}' con cambio de contraseña forzado."
            creados=$((creados + 1))
        fi

        # 5. Asignar grupos secundarios si existen
        if [[ -n "${grupos_secundarios}" ]]; then
            IFS=',' read -ra lista_sec <<< "${grupos_secundarios}"
            for gsec in "${lista_sec[@]}"; do
                gsec="$(echo "${gsec}" | xargs)"
                [[ -z "${gsec}" ]] && continue
                if ! getent group "${gsec}" >/dev/null 2>&1; then
                    groupadd "${gsec}"
                    log "INFO" "Grupo secundario '${gsec}' creado automáticamente."
                fi
                usermod -aG "${gsec}" "${usuario}"
            done
            log "INFO" "Usuario '${usuario}' agregado a grupos secundarios: ${grupos_secundarios}"
        fi

        # 6. Configurar políticas de vigencia de contraseña y fecha de expiración de cuenta
        chage -M "${PASS_MAX_DAYS}" -m "${PASS_MIN_DAYS}" -W "${PASS_WARN_DAYS}" "${usuario}"
        if [[ -n "${fecha_exp}" ]]; then
            chage -E "${fecha_exp}" "${usuario}"
            log "INFO" "Expiración de cuenta para '${usuario}' fijada en: ${fecha_exp}"
        fi

    done < "${CSV_FILE}"

    log "INFO" "=== Resumen: ${creados} usuarios creados, ${actualizados} actualizados ==="
}

# --- Ejecución principal ---
verificar_root
touch "${LOG_FILE}"
chmod 640 "${LOG_FILE}"
verificar_csv
crear_grupos
procesar_usuarios

echo ""
echo "Proceso completado. Consulte el log en: ${LOG_FILE}"
