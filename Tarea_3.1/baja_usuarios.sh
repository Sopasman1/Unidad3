#!/usr/bin/env bash
# ==============================================================================
# Script: baja_usuarios.sh
# Descripción: Baja segura y automatizada de cuentas de usuario en Ubuntu Server.
#              Antes de eliminar una cuenta:
#                1. Bloquea el acceso (usermod -L) y fija expiración inmediata.
#                2. Finaliza procesos activos del usuario.
#                3. Genera un respaldo comprimido de /home/<usuario> en
#                   /var/backups/usuarios_baja/ (a menos que se use --sin-respaldo).
#                4. Elimina la cuenta y su directorio home.
#                5. Registra cada acción en /var/log/gestion_usuarios.log.
#
# Uso:
#   Baja individual:  sudo ./baja_usuarios.sh -u bcastillo
#   Baja desde CSV:   sudo ./baja_usuarios.sh -f usuarios_baja.csv
#   Sin respaldo:     sudo ./baja_usuarios.sh -u bcastillo --sin-respaldo
#   Simulación:       sudo ./baja_usuarios.sh -u bcastillo --dry-run
# ==============================================================================

set -euo pipefail

LOG_FILE="/var/log/gestion_usuarios.log"
BACKUP_DIR="/var/backups/usuarios_baja"

MODO=""
OBJETIVO=""
HACER_RESPALDO=true
DRY_RUN=false

log() {
    local nivel="$1"
    shift
    local timestamp
    timestamp="$(date '+%Y-%m-%d %H:%M:%S')"
    echo "[${timestamp}] [${nivel}] $*" | tee -a "${LOG_FILE}"
}

mostrar_ayuda() {
    cat <<EOF
Uso: sudo $0 [OPCIONES]

Opciones obligatorias (elegir una):
  -u, --usuario <nombre>   Da de baja a un único usuario.
  -f, --archivo <csv>      Da de baja a todos los usuarios listados en la primera columna del CSV.

Opciones adicionales:
  --sin-respaldo           Omite el respaldo previo del directorio /home/<usuario>.
  --dry-run                Muestra las acciones que se realizarían sin ejecutar cambios.
  -h, --help               Muestra esta ayuda.
EOF
}

verificar_root() {
    if [[ "${EUID}" -ne 0 ]]; then
        echo "ERROR: Este script debe ejecutarse como root (use sudo)." >&2
        exit 1
    fi
}

dar_de_baja_usuario() {
    local usuario="$1"
    usuario="${usuario//$'\r'/}"
    usuario="$(echo "${usuario}" | xargs)"

    [[ -z "${usuario}" ]] && return 0

    # Protección contra bajas accidentales de cuentas críticas del sistema
    local uid_usuario
    if ! id "${usuario}" >/dev/null 2>&1; then
        log "WARN" "El usuario '${usuario}' no existe en el sistema. Se omite."
        return 0
    fi

    uid_usuario="$(id -u "${usuario}")"
    if [[ "${uid_usuario}" -lt 1000 || "${usuario}" == "root" || "${usuario}" == "${SUDO_USER:-}" ]]; then
        log "ERROR" "Operación rechazada: '${usuario}' (UID ${uid_usuario}) es una cuenta del sistema o la sesión actual."
        return 1
    fi

    local home_dir
    home_dir="$(getent passwd "${usuario}" | cut -d: -f6)"

    if [[ "${DRY_RUN}" == true ]]; then
        log "DRY-RUN" "Se bloquearía, respaldaría (${HACER_RESPALDO}) y eliminaría a '${usuario}' (home: ${home_dir})."
        return 0
    fi

    log "INFO" "Iniciando baja segura para el usuario '${usuario}'..."

    # 1. Bloquear contraseña y expirar cuenta inmediatamente
    usermod -L -e 1 "${usuario}"
    log "INFO" "Cuenta '${usuario}' bloqueada y expirada."

    # 2. Finalizar procesos activos del usuario si existen
    if pgrep -u "${usuario}" >/dev/null 2>&1; then
        pkill -TERM -u "${usuario}" || true
        sleep 2
        pkill -KILL -u "${usuario}" 2>/dev/null || true
        log "INFO" "Procesos activos de '${usuario}' finalizados."
    fi

    # 3. Respaldar directorio home antes de eliminar
    if [[ "${HACER_RESPALDO}" == true && -d "${home_dir}" ]]; then
        mkdir -p "${BACKUP_DIR}"
        chmod 700 "${BACKUP_DIR}"
        local fecha_ts
        fecha_ts="$(date '+%Y%m%d_%H%M%S')"
        local archivo_backup="${BACKUP_DIR}/${usuario}_home_${fecha_ts}.tar.gz"
        tar -czf "${archivo_backup}" -C "$(dirname "${home_dir}")" "$(basename "${home_dir}")"
        chmod 600 "${archivo_backup}"
        log "OK" "Respaldo de ${home_dir} guardado en ${archivo_backup}."
    fi

    # 4. Eliminar usuario, directorio home y cola de correo
    userdel -r "${usuario}" 2>/dev/null || userdel "${usuario}"
    log "OK" "Usuario '${usuario}' eliminado del sistema correctamente."
}

# --- Parseo de argumentos ---
while [[ $# -gt 0 ]]; do
    case "$1" in
        -u|--usuario)
            MODO="usuario"
            OBJETIVO="${2:-}"
            shift 2
            ;;
        -f|--archivo)
            MODO="archivo"
            OBJETIVO="${2:-}"
            shift 2
            ;;
        --sin-respaldo)
            HACER_RESPALDO=false
            shift
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        -h|--help)
            mostrar_ayuda
            exit 0
            ;;
        *)
            echo "Opción desconocida: $1" >&2
            mostrar_ayuda
            exit 1
            ;;
    esac
done

if [[ -z "${MODO}" || -z "${OBJETIVO}" ]]; then
    mostrar_ayuda
    exit 1
fi

verificar_root
touch "${LOG_FILE}"
chmod 640 "${LOG_FILE}"

if [[ "${MODO}" == "usuario" ]]; then
    dar_de_baja_usuario "${OBJETIVO}"
elif [[ "${MODO}" == "archivo" ]]; then
    if [[ ! -f "${OBJETIVO}" ]]; then
        log "ERROR" "No se encontró el archivo CSV: ${OBJETIVO}"
        exit 1
    fi
    linea_num=0
    while IFS=, read -r usuario_col _; do
        linea_num=$((linea_num + 1))
        usuario_col="${usuario_col//$'\r'/}"
        [[ "${linea_num}" -eq 1 && "${usuario_col}" == "usuario" ]] && continue
        dar_de_baja_usuario "${usuario_col}"
    done < "${OBJETIVO}"
fi

echo "Operación de baja finalizada. Revise el log en: ${LOG_FILE}"
