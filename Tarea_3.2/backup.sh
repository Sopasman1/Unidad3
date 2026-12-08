#!/usr/bin/env bash
# ==============================================================================
# Script: backup.sh
# Descripción: Sistema automatizado de respaldos comprimidos (Full, Incremental
#              y Diferencial) con preservación de ACLs/permisos POSIX, montaje
#              automático de medio secundario, verificación de integridad SHA256,
#              rotación por política de retención, transferencia remota opcional
#              vía rsync/SSH y registro de auditoría detallado.
#
# Uso:
#   sudo ./backup.sh full
#   sudo ./backup.sh incremental
#   sudo ./backup.sh diferencial
#   sudo ./backup.sh full /ruta/alternativa/backup.conf
# ==============================================================================

set -euo pipefail

TIPO="${1:-}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ -n "${2:-}" ]]; then
    CONF_FILE="$2"
elif [[ -f "/etc/novatech/backup.conf" ]]; then
    CONF_FILE="/etc/novatech/backup.conf"
else
    CONF_FILE="${SCRIPT_DIR}/backup.conf"
fi

mostrar_ayuda() {
    echo "Uso: sudo $0 {full|incremental|diferencial} [ruta_backup.conf]"
}

if [[ "${EUID}" -ne 0 ]]; then
    echo "ERROR: Este script debe ejecutarse como root (sudo)." >&2
    exit 1
fi

if [[ "${TIPO}" != "full" && "${TIPO}" != "incremental" && "${TIPO}" != "diferencial" ]]; then
    mostrar_ayuda
    exit 1
fi

if [[ ! -f "${CONF_FILE}" ]]; then
    echo "ERROR: No se encontró archivo de configuración en: ${CONF_FILE}" >&2
    exit 1
fi

# Cargar variables de configuración
# shellcheck source=/dev/null
source "${CONF_FILE}"

mkdir -p "${DIR_LOGS}"
FECHA_DIA="$(date '+%Y%m%d')"
TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
LOG_FILE="${DIR_LOGS}/backup_${FECHA_DIA}.log"
INICIO_EPOCH="$(date +%s)"

log() {
    local nivel="$1"
    shift
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [${nivel}] $*" | tee -a "${LOG_FILE}"
}

montar_medio_secundario() {
    mkdir -p "${PUNTO_MONTAJE_RESPALDO}"
    if mountpoint -q "${PUNTO_MONTAJE_RESPALDO}"; then
        log "INFO" "Medio secundario ya montado en ${PUNTO_MONTAJE_RESPALDO}."
    else
        log "INFO" "Montando medio secundario en ${PUNTO_MONTAJE_RESPALDO}..."
        if mount "${PUNTO_MONTAJE_RESPALDO}" 2>/dev/null; then
            log "OK" "Montaje exitoso mediante /etc/fstab."
        elif [[ -b "${DISPOSITIVO_RESPALDO}" ]] && mount "${DISPOSITIVO_RESPALDO}" "${PUNTO_MONTAJE_RESPALDO}"; then
            log "OK" "Montaje directo exitoso de ${DISPOSITIVO_RESPALDO}."
        else
            log "ERROR" "No fue posible montar el medio secundario (${DISPOSITIVO_RESPALDO} -> ${PUNTO_MONTAJE_RESPALDO})."
            exit 1
        fi
    fi

    mkdir -p "${DIR_BASE_RESPALDOS}"/{full,incremental,diferencial} "${DIR_METADATOS}"
    chmod 700 "${DIR_BASE_RESPALDOS}"
}

construir_origenes_relativos() {
    ORIGENES_REL=()
    for ruta in ${ORIGENES}; do
        if [[ -e "${ruta}" ]]; then
            ORIGENES_REL+=("${ruta#/}")
        else
            log "WARN" "La ruta configurada no existe y se omitirá: ${ruta}"
        fi
    done

    if [[ "${#ORIGENES_REL[@]}" -eq 0 ]]; then
        log "ERROR" "No existen rutas válidas para respaldar."
        exit 1
    fi
}

ejecutar_respaldo() {
    local snar_base="${DIR_METADATOS}/snapshot_base.snar"
    local snar_incr="${DIR_METADATOS}/snapshot_incr.snar"
    local snar_en_uso=""
    local snar_temp=""

    # Si no existe un respaldo full base, promover automáticamente a full
    if [[ "${TIPO}" == "incremental" && ! -f "${snar_incr}" ]]; then
        log "WARN" "No existe snapshot previo para incremental; se ejecutará respaldo FULL base."
        TIPO="full"
    elif [[ "${TIPO}" == "diferencial" && ! -f "${snar_base}" ]]; then
        log "WARN" "No existe snapshot base para diferencial; se ejecutará respaldo FULL base."
        TIPO="full"
    fi

    local dir_destino="${DIR_BASE_RESPALDOS}/${TIPO}"
    local nombre_archivo="novatech_${TIPO}_${TIMESTAMP}.tar.gz"
    local ruta_archivo="${dir_destino}/${nombre_archivo}"
    local ruta_sha="${ruta_archivo}.sha256"

    case "${TIPO}" in
        full)
            rm -f "${snar_base}" "${snar_incr}"
            snar_en_uso="${snar_base}"
            ;;
        incremental)
            snar_en_uso="${snar_incr}"
            ;;
        diferencial)
            snar_temp="$(mktemp)"
            cp -p "${snar_base}" "${snar_temp}"
            snar_en_uso="${snar_temp}"
            ;;
    esac

    log "INFO" "Iniciando respaldo tipo '${TIPO^^}' -> ${ruta_archivo}"
    log "INFO" "Orígenes incluidos: ${ORIGENES_REL[*]}"

    # tar con soporte de ACLs, atributos extendidos, permisos POSIX y snapshot incremental
    tar --create \
        --gzip \
        --preserve-permissions \
        --acls \
        --xattrs \
        --listed-incremental="${snar_en_uso}" \
        --directory=/ \
        --file="${ruta_archivo}" \
        "${ORIGENES_REL[@]}"

    # Si fue FULL, inicializar snapshot incremental como copia del base
    if [[ "${TIPO}" == "full" ]]; then
        cp -p "${snar_base}" "${snar_incr}"
    fi

    # Limpiar snapshot temporal de respaldo diferencial
    [[ -n "${snar_temp}" && -f "${snar_temp}" ]] && rm -f "${snar_temp}"

    chmod 600 "${ruta_archivo}"

    # Generar hash SHA256 y verificar integridad del paquete comprimido
    (cd "${dir_destino}" && sha256sum "${nombre_archivo}" > "${ruta_sha}")
    chmod 600 "${ruta_sha}"

    log "INFO" "Verificando integridad SHA256 y estructura del archivo tar.gz..."
    (cd "${dir_destino}" && sha256sum -c "${ruta_sha}" >> "${LOG_FILE}" 2>&1)
    tar -tzf "${ruta_archivo}" > /dev/null

    local tamano
    tamano="$(du -h "${ruta_archivo}" | awk '{print $1}')"
    log "OK" "Respaldo verificado correctamente. Archivo: ${nombre_archivo} | Tamaño: ${tamano}"
}

aplicar_retencion() {
    log "INFO" "Aplicando política de retención (Full=${RETENCION_FULL_DIAS}d, Incr=${RETENCION_INCR_DIAS}d, Diff=${RETENCION_DIFF_DIAS}d)..."
    find "${DIR_BASE_RESPALDOS}/full"        -type f -mtime "+${RETENCION_FULL_DIAS}" -print -delete >> "${LOG_FILE}" 2>&1 || true
    find "${DIR_BASE_RESPALDOS}/incremental" -type f -mtime "+${RETENCION_INCR_DIAS}" -print -delete >> "${LOG_FILE}" 2>&1 || true
    find "${DIR_BASE_RESPALDOS}/diferencial" -type f -mtime "+${RETENCION_DIFF_DIAS}" -print -delete >> "${LOG_FILE}" 2>&1 || true
}

transferir_remoto() {
    if [[ "${HABILITAR_REMOTO}" == "true" ]]; then
        log "INFO" "Sincronizando respaldos hacia servidor remoto ${REMOTO_USUARIO}@${REMOTO_HOST}:${REMOTO_RUTA}..."
        rsync -avz --delete \
            -e "ssh -i ${REMOTO_LLAVE_SSH} -o StrictHostKeyChecking=accept-new" \
            "${DIR_BASE_RESPALDOS}/" \
            "${REMOTO_USUARIO}@${REMOTO_HOST}:${REMOTO_RUTA}/" >> "${LOG_FILE}" 2>&1
        log "OK" "Transferencia remota completada."
    else
        log "INFO" "Transferencia remota deshabilitada en backup.conf (almacenamiento en medio secundario local activo)."
    fi
}

# --- Ejecución principal ---
log "INFO" "======================================================================"
log "INFO" "INICIO DE TRABAJO DE RESPALDO (${TIPO^^}) | Host: $(hostname)"
montar_medio_secundario
construir_origenes_relativos
ejecutar_respaldo
aplicar_retencion
transferir_remoto

if [[ "${DESMONTAR_AL_FINALIZAR}" == "true" ]]; then
    umount "${PUNTO_MONTAJE_RESPALDO}"
    log "INFO" "Medio secundario desmontado tras finalizar respaldo."
fi

FIN_EPOCH="$(date +%s)"
DURACION=$((FIN_EPOCH - INICIO_EPOCH))
log "INFO" "FIN DE TRABAJO DE RESPALDO | Duración: ${DURACION}s | Espacio libre en ${PUNTO_MONTAJE_RESPALDO}: $(df -h "${PUNTO_MONTAJE_RESPALDO}" | awk 'NR==2{print $4 " (" $5 " usado)"}')"
log "INFO" "======================================================================"
