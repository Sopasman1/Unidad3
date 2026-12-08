#!/usr/bin/env bash
# ==============================================================================
# Script: validar_tarea_3_3.sh
# Descripción: Recopila evidencia estructurada de todos los servicios de la
#              Tarea 3.3: RAID 5 (mdadm), Samba, NFS y servidor de impresión CUPS.
# Uso:         sudo ./validar_tarea_3_3.sh
# ==============================================================================

set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
    echo "ERROR: Ejecute este script con sudo." >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPORTE="${SCRIPT_DIR}/evidencia_validacion_3_3.txt"

generar_reporte() {
    echo "=============================================================================="
    echo " REPORTE DE VALIDACIÓN - UNIDAD 3 / TAREA 3.3"
    echo " Fecha: $(date '+%Y-%m-%d %H:%M:%S') | Host: $(hostname) | IP: $(hostname -I | awk '{print $1}')"
    echo "=============================================================================="

    echo ""
    echo "--- 1. ESTADO DEL ARREGLO RAID 5 (/proc/mdstat y mdadm --detail) ---"
    cat /proc/mdstat
    echo ""
    mdadm --detail /dev/md0 || true
    echo ""
    findmnt /srv/nas_raid5 || true

    echo ""
    echo "--- 2. SERVIDOR SAMBA (testparm y estado del servicio) ---"
    systemctl is-active smbd nmbd || true
    testparm -s 2>/dev/null | grep -E '^\[|path =|valid users|write list|read list' || true
    pdbedit -L || true

    echo ""
    echo "--- 3. SERVIDOR NFS (exportfs y showmount) ---"
    systemctl is-active nfs-kernel-server || true
    exportfs -v || true
    showmount -e localhost || true
    findmnt /mnt/prueba_nfs || true

    echo ""
    echo "--- 4. SERVIDOR DE IMPRESIÓN CUPS (colas, prioridades y TCP/IP :631) ---"
    systemctl is-active cups || true
    ss -tlnp | grep ':631' || true
    echo ""
    lpstat -t || true
    echo ""
    for cola in Impresora_Finanzas_Alta Impresora_Operaciones_Media Impresora_General_Baja; do
        echo ">>> Opciones de ${cola}:"
        lpoptions -p "${cola}" || true
    done

    echo ""
    echo "--- 5. HISTORIAL DE TRABAJOS COMPLETADOS EN CUPS ---"
    lpstat -W completed -o | tail -n 10 || true

    echo ""
    echo "=============================================================================="
    echo " FIN DEL REPORTE"
    echo "=============================================================================="
}

generar_reporte | tee "${REPORTE}"
echo ""
echo "Evidencia guardada en: ${REPORTE}"
