#!/usr/bin/env bash
# ==============================================================================
# Script: validar_tarea_3_1.sh
# Descripción: Genera un reporte de auditoría y verificación de todos los
#              elementos implementados en la Tarea 3.1 (grupos, usuarios, home,
#              expiración, sudoers, pam_faillock y pam_time).
#              Ideal para capturar evidencias para el Manual Técnico en PDF.
# Uso:         sudo ./validar_tarea_3_1.sh
# ==============================================================================

set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
    echo "ERROR: Ejecute este script con sudo." >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPORTE="${SCRIPT_DIR}/evidencia_validacion_3_1.txt"

USUARIOS=(aperez rnavarro mgarcia clopez jramirez amendoza bcastillo)
GRUPOS=(sistemas finanzas operaciones auditores soporte_remoto respaldos)

generar_reporte() {
    echo "=============================================================================="
    echo " REPORTE DE VALIDACIÓN - UNIDAD 3 / TAREA 3.1"
    echo " Fecha: $(date '+%Y-%m-%d %H:%M:%S') | Host: $(hostname)"
    echo "=============================================================================="

    echo ""
    echo "--- 1. GRUPOS DEPARTAMENTALES Y ROLES ---"
    for g in "${GRUPOS[@]}"; do
        getent group "${g}" || echo "FALTA GRUPO: ${g}"
    done

    echo ""
    echo "--- 2. USUARIOS, GRUPOS SECUNDARIOS Y PERMISOS DE /home ---"
    for u in "${USUARIOS[@]}"; do
        if id "${u}" >/dev/null 2>&1; then
            echo "Usuario: $(id "${u}")"
            ls -ld "/home/${u}"
        else
            echo "NO EXISTE: ${u}"
        fi
    done

    echo ""
    echo "--- 3. POLÍTICAS DE CONTRASEÑA Y EXPIRACIÓN (chage -l) ---"
    for u in aperez mgarcia bcastillo; do
        if id "${u}" >/dev/null 2>&1; then
            echo ">>> ${u}:"
            chage -l "${u}"
        fi
    done

    echo ""
    echo "--- 4. CONTROL DE SUDOERS (sudo -l -U) ---"
    for u in aperez rnavarro mgarcia jramirez; do
        if id "${u}" >/dev/null 2>&1; then
            echo ">>> Privilegios sudo de ${u}:"
            sudo -l -U "${u}" || true
        fi
    done

    echo ""
    echo "--- 5. POLÍTICA DE BLOQUEO POR INTENTOS FALLIDOS (faillock) ---"
    grep -Ev '^\s*#|^\s*$' /etc/security/faillock.conf || true
    echo ""
    echo "Integración en /etc/pam.d/common-auth:"
    grep -n "faillock" /etc/pam.d/common-auth || echo "No detectado en common-auth"
    echo "Integración en /etc/pam.d/common-account:"
    grep -n "faillock" /etc/pam.d/common-account || echo "No detectado en common-account"

    echo ""
    echo "--- 6. POLÍTICA DE HORARIOS DE ACCESO (pam_time) ---"
    sed -n '/INICIO POLITICA HORARIOS TAREA 3.1/,/FIN POLITICA HORARIOS TAREA 3.1/p' /etc/security/time.conf || true
    echo ""
    echo "Integración en /etc/pam.d/sshd y /etc/pam.d/login:"
    grep -Hn "pam_time.so" /etc/pam.d/sshd /etc/pam.d/login || true

    echo ""
    echo "=============================================================================="
    echo " FIN DEL REPORTE"
    echo "=============================================================================="
}

generar_reporte | tee "${REPORTE}"
echo ""
echo "Evidencia guardada en: ${REPORTE}"
