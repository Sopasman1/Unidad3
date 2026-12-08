#!/usr/bin/env bash
# ==============================================================================
# Script: restaurar_respaldo.sh
# Descripción: Restaura archivos o volúmenes completos desde respaldos .tar.gz
#              generados por backup.sh, verificando previamente su firma SHA256
#              y preservando permisos POSIX + ACLs.
#
# Uso:
#   Restaurar en directorio de prueba (recomendado para validación):
#     sudo ./restaurar_respaldo.sh -a /mnt/respaldos/novatech/full/novatech_full_XXX.tar.gz -d /tmp/restauracion_prueba
#
#   Restaurar un solo archivo eliminado en su ruta original (/):
#     sudo ./restaurar_respaldo.sh -a /mnt/respaldos/novatech/full/novatech_full_XXX.tar.gz -d / -e srv/departamentos/finanzas/presupuesto_2026.txt
# ==============================================================================

set -euo pipefail

ARCHIVO_TAR=""
DESTINO=""
ELEMENTO=""
LOG_FILE="/var/log/respaldos/restauraciones.log"

mostrar_ayuda() {
    cat <<EOF
Uso: sudo $0 -a <archivo.tar.gz> -d <directorio_destino> [-e <ruta_interna_especifica>]

Opciones:
  -a, --archivo <tar.gz>   Ruta al archivo de respaldo a restaurar.
  -d, --destino <dir>      Directorio donde se extraerá (use '/' para restaurar en ruta original).
  -e, --elemento <ruta>    (Opcional) Ruta relativa interna a restaurar (ej. srv/departamentos/finanzas/presupuesto_2026.txt).
  -h, --help               Muestra esta ayuda.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -a|--archivo) ARCHIVO_TAR="${2:-}"; shift 2 ;;
        -d|--destino) DESTINO="${2:-}"; shift 2 ;;
        -e|--elemento) ELEMENTO="${2:-}"; shift 2 ;;
        -h|--help) mostrar_ayuda; exit 0 ;;
        *) echo "Opción desconocida: $1" >&2; mostrar_ayuda; exit 1 ;;
    esac
done

if [[ "${EUID}" -ne 0 ]]; then
    echo "ERROR: Ejecute este script como root (sudo)." >&2
    exit 1
fi

if [[ -z "${ARCHIVO_TAR}" || -z "${DESTINO}" ]]; then
    mostrar_ayuda
    exit 1
fi

if [[ ! -f "${ARCHIVO_TAR}" ]]; then
    echo "ERROR: No existe el archivo de respaldo: ${ARCHIVO_TAR}" >&2
    exit 1
fi

mkdir -p "$(dirname "${LOG_FILE}")" "${DESTINO}"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$1] ${*:2}" | tee -a "${LOG_FILE}"
}

log "INFO" "=== Iniciando restauración verificada ==="
log "INFO" "Archivo origen: ${ARCHIVO_TAR}"
log "INFO" "Destino: ${DESTINO}"

# 1. Validar integridad SHA256 antes de extraer
ARCHIVO_SHA="${ARCHIVO_TAR}.sha256"
if [[ -f "${ARCHIVO_SHA}" ]]; then
    log "INFO" "Verificando firma SHA256 (${ARCHIVO_SHA})..."
    (cd "$(dirname "${ARCHIVO_TAR}")" && sha256sum -c "$(basename "${ARCHIVO_SHA}")")
    log "OK" "Integridad SHA256 validada correctamente."
else
    log "WARN" "No se encontró archivo .sha256 adjunto; se verificará solo la estructura tar.gz."
    tar -tzf "${ARCHIVO_TAR}" > /dev/null
fi

# 2. Extraer preservando permisos POSIX, ACLs y atributos extendidos
if [[ -n "${ELEMENTO}" ]]; then
    ELEMENTO="${ELEMENTO#/}"
    log "INFO" "Restaurando elemento específico: ${ELEMENTO}"
    tar --extract \
        --gzip \
        --listed-incremental=/dev/null \
        --preserve-permissions \
        --same-owner \
        --acls \
        --xattrs \
        --directory="${DESTINO}" \
        --file="${ARCHIVO_TAR}" \
        "${ELEMENTO}"
else
    log "INFO" "Restaurando contenido completo del paquete..."
    tar --extract \
        --gzip \
        --listed-incremental=/dev/null \
        --preserve-permissions \
        --same-owner \
        --acls \
        --xattrs \
        --directory="${DESTINO}" \
        --file="${ARCHIVO_TAR}"
fi

log "OK" "Restauración completada exitosamente en ${DESTINO}."
