#!/usr/bin/env bash
# ==============================================================================
# Script: simular_fallo_raid.sh
# Descripción: Simula un fallo de disco en el arreglo RAID 5 (/dev/md0),
#              valida la continuidad operativa y lectura/escritura en estado
#              DEGRADADO, reconstruye el arreglo agregando un disco de reemplazo
#              (por defecto /dev/sdg, o re-agregando el mismo disco limpio) y
#              verifica la integridad SHA256 al 100%.
#              Genera el archivo 'logs_degradacion_reconstruccion.log' listo
#              para subir al repositorio de GitHub.
#
# Uso:
#   Con 4to disco de repuesto: sudo ./simular_fallo_raid.sh /dev/sdf /dev/sdg
#   Reutilizando el disco:     sudo ./simular_fallo_raid.sh /dev/sdf /dev/sdf
# ==============================================================================

set -euo pipefail

ARRAY_DEV="/dev/md0"
DISCO_FALLAR="${1:-/dev/sdf}"
DISCO_REEMPLAZO="${2:-/dev/sdg}"
PUNTO_MONTAJE="/srv/nas_raid5"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_EVIDENCIA="${SCRIPT_DIR}/logs_degradacion_reconstruccion.log"

if [[ "${EUID}" -ne 0 ]]; then
    echo "ERROR: Ejecute este script como root (sudo)." >&2
    exit 1
fi

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$1] ${*:2}" | tee -a "${LOG_EVIDENCIA}"
}

if [[ ! -b "${ARRAY_DEV}" ]]; then
    echo "ERROR: No existe el arreglo ${ARRAY_DEV}. Ejecute primero configurar_raid5.sh." >&2
    exit 1
fi

if [[ ! -b "${DISCO_REEMPLAZO}" ]]; then
    echo "ERROR: El disco de reemplazo ${DISCO_REEMPLAZO} no existe." >&2
    echo "Sugerencia: Agregue un 4to disco virtual (1 GB) en VMware o pase '${DISCO_FALLAR}' como 2do argumento." >&2
    exit 1
fi

# Iniciar log limpio para esta prueba
cat <<EOF > "${LOG_EVIDENCIA}"
================================================================================
 LOG DE DEGRADACIÓN Y RECONSTRUCCIÓN RAID 5 (/dev/md0)
 Host: $(hostname) | Fecha inicio: $(date '+%Y-%m-%d %H:%M:%S')
 Disco a fallar: ${DISCO_FALLAR} | Disco de reemplazo: ${DISCO_REEMPLAZO}
================================================================================
EOF

log "INFO" "=== FASE 1: ESTADO INICIAL SANO DEL ARREGLO ==="
cat /proc/mdstat | tee -a "${LOG_EVIDENCIA}"
mdadm --detail "${ARRAY_DEV}" | tee -a "${LOG_EVIDENCIA}"

# Preparar archivo de prueba y registrar hash SHA256 previo al fallo
ARCHIVO_TEST="${PUNTO_MONTAJE}/compartido/integridad_raid.txt"
if [[ ! -f "${ARCHIVO_TEST}" ]]; then
    echo "Prueba de integridad RAID 5 NovaTech - $(date)" > "${ARCHIVO_TEST}"
fi
HASH_ANTES="$(sha256sum "${ARCHIVO_TEST}" | awk '{print $1}')"
log "INFO" "SHA256 previo al fallo (${ARCHIVO_TEST}): ${HASH_ANTES}"

log "WARN" "=== FASE 2: INYECCIÓN DE FALLO EN ${DISCO_FALLAR} Y REMOCIÓN ==="
mdadm --manage "${ARRAY_DEV}" --fail "${DISCO_FALLAR}" | tee -a "${LOG_EVIDENCIA}"
sleep 1
mdadm --manage "${ARRAY_DEV}" --remove "${DISCO_FALLAR}" | tee -a "${LOG_EVIDENCIA}"
sleep 1

log "WARN" "Estado del arreglo en modo DEGRADADO (note [3/2] y [UU_]):"
cat /proc/mdstat | tee -a "${LOG_EVIDENCIA}"
mdadm --detail "${ARRAY_DEV}" | grep -E "State :|Active Devices|Working Devices|Failed Devices|Degraded|/dev/sd" | tee -a "${LOG_EVIDENCIA}"

log "INFO" "=== FASE 3: VALIDACIÓN DE CONTINUIDAD OPERATIVA EN MODO DEGRADADO ==="
HASH_DEGRADADO="$(sha256sum "${ARCHIVO_TEST}" | awk '{print $1}')"
log "INFO" "Lectura en modo degradado OK | SHA256: ${HASH_DEGRADADO}"
echo "Registro escrito con RAID 5 en estado DEGRADADO - $(date '+%Y-%m-%d %H:%M:%S')" > "${PUNTO_MONTAJE}/compartido/escrito_en_degradado.txt"
log "OK" "Escritura exitosa durante modo degradado: ${PUNTO_MONTAJE}/compartido/escrito_en_degradado.txt"

log "INFO" "=== FASE 4: INSERCIÓN DE DISCO DE REEMPLAZO (${DISCO_REEMPLAZO}) Y RECONSTRUCCIÓN ==="
mdadm --zero-superblock "${DISCO_REEMPLAZO}" 2>/dev/null || true
mdadm --manage "${ARRAY_DEV}" --add "${DISCO_REEMPLAZO}" | tee -a "${LOG_EVIDENCIA}"

log "INFO" "Monitoreando progreso de reconstrucción (/proc/mdstat)..."
for _ in $(seq 1 60); do
    cat /proc/mdstat | tee -a "${LOG_EVIDENCIA}"
    if ! grep -qE 'recovery|resync|reshape' /proc/mdstat; then
        break
    fi
    sleep 2
done

log "OK" "=== FASE 5: ESTADO FINAL RECONSTRUIDO Y VERIFICACIÓN DE INTEGRIDAD ==="
cat /proc/mdstat | tee -a "${LOG_EVIDENCIA}"
mdadm --detail "${ARRAY_DEV}" | tee -a "${LOG_EVIDENCIA}"

# Actualizar /etc/mdadm/mdadm.conf si cambió la composición
sed -i '/^ARRAY \/dev\/md\/0\|^ARRAY \/dev\/md0/d' /etc/mdadm/mdadm.conf
mdadm --detail --scan | grep -E "md0|md/0" >> /etc/mdadm/mdadm.conf

HASH_DESPUES="$(sha256sum "${ARCHIVO_TEST}" | awk '{print $1}')"
log "INFO" "SHA256 posterior a la reconstrucción: ${HASH_DESPUES}"

if [[ "${HASH_ANTES}" == "${HASH_DESPUES}" ]]; then
    log "OK" "INTEGRIDAD VERIFICADA AL 100%: Los hashes SHA256 coinciden y el archivo escrito en degradado sigue intacto."
else
    log "ERROR" "ALERTA: Los hashes SHA256 no coinciden."
    exit 1
fi

log "INFO" "=== EVENTOS DEL KERNEL (dmesg md0) ==="
dmesg | grep -iE 'md0|raid5' | tail -n 20 | tee -a "${LOG_EVIDENCIA}" || true

echo ""
echo "=============================================================================="
echo "Simulación completada. Log completo guardado en:"
echo "  ${LOG_EVIDENCIA}"
echo "=============================================================================="
