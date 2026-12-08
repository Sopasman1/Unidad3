#!/usr/bin/env bash
# ==============================================================================
# Script: validar_tarea_3_2.sh
# Descripción: Recopila evidencia estructurada de la Tarea 3.2:
#              - Montaje con acl, usrquota y grpquota
#              - Permisos POSIX (SGID / Sticky Bit) y ACLs (getfacl)
#              - Reporte de cuotas por usuario y grupo (repquota -aug)
#              - Programación cron activa, archivos de respaldo y logs
# Uso:         sudo ./validar_tarea_3_2.sh
# ==============================================================================

set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
    echo "ERROR: Ejecute este script con sudo." >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPORTE="${SCRIPT_DIR}/evidencia_validacion_3_2.txt"

generar_reporte() {
    echo "=============================================================================="
    echo " REPORTE DE VALIDACIÓN - UNIDAD 3 / TAREA 3.2"
    echo " Fecha: $(date '+%Y-%m-%d %H:%M:%S') | Host: $(hostname)"
    echo "=============================================================================="

    echo ""
    echo "--- 1. DISCOS, PUNTOS DE MONTAJE Y OPCIONES DE CUOTAS/ACL ---"
    lsblk -f
    echo ""
    findmnt /srv/departamentos /mnt/respaldos || true

    echo ""
    echo "--- 2. PERMISOS POSIX AVANZADOS (SGID y STICKY BIT) ---"
    ls -ld /srv/departamentos /srv/departamentos/*

    echo ""
    echo "--- 3. LISTAS DE CONTROL DE ACCESO (getfacl) ---"
    for dir in /srv/departamentos/sistemas /srv/departamentos/finanzas /srv/departamentos/operaciones /srv/departamentos/proyectos_mixtos; do
        if [[ -d "${dir}" ]]; then
            echo ">>> ${dir}"
            getfacl -p "${dir}"
        fi
    done

    echo ""
    echo "--- 4. CUOTAS DE DISCO ACTIVAS (repquota -ug /srv/departamentos) ---"
    repquota -ug /srv/departamentos || true

    echo ""
    echo "--- 5. CRONTAB DE RESPALDOS CONFIGURADO ---"
    if [[ -f /etc/cron.d/respaldos_novatech ]]; then
        cat /etc/cron.d/respaldos_novatech
    else
        echo "AVISO: /etc/cron.d/respaldos_novatech aún no ha sido copiado."
    fi

    echo ""
    echo "--- 6. RESPALDOS GENERADOS EN MEDIO SECUNDARIO (/mnt/respaldos/novatech) ---"
    if [[ -d /mnt/respaldos/novatech ]]; then
        find /mnt/respaldos/novatech -maxdepth 2 -ls
    else
        echo "AVISO: Aún no existen respaldos en /mnt/respaldos/novatech."
    fi

    echo ""
    echo "--- 7. ÚLTIMAS LÍNEAS DEL LOG DE RESPALDOS ---"
    tail -n 30 /var/log/respaldos/backup_*.log 2>/dev/null || echo "Sin logs registrados todavía."

    echo ""
    echo "=============================================================================="
    echo " FIN DEL REPORTE"
    echo "=============================================================================="
}

generar_reporte | tee "${REPORTE}"
echo ""
echo "Evidencia guardada en: ${REPORTE}"
