#!/usr/bin/env bash
# ==============================================================================
# Script: configurar_cups.sh
# Descripción: Instala y configura el servidor de impresión CUPS con controlador
#              virtual PDF (printer-driver-cups-pdf) en Ubuntu Server 24.04 LTS:
#                - Habilita interfaz web y compartición por TCP/IP (IPP :631).
#                - Asigna permisos de administración de impresión (lpadmin).
#                - Crea 3 colas con prioridades diferenciadas:
#                    1. Impresora_Finanzas_Alta    (prioridad 90)
#                    2. Impresora_Operaciones_Media (prioridad 50)
#                    3. Impresora_General_Baja     (prioridad 20, por defecto)
#                - Ejecuta una demostración automatizada de prioridades en cola.
#
# Uso:         sudo ./configurar_cups.sh
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_FILE="/var/log/cups_setup.log"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$1] ${*:2}" | tee -a "${LOG_FILE}"
}

if [[ "${EUID}" -ne 0 ]]; then
    echo "ERROR: Ejecute este script como root (sudo)." >&2
    exit 1
fi

touch "${LOG_FILE}"

log "INFO" "=== Fase 1: Instalación de CUPS y controlador virtual CUPS-PDF ==="
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y cups cups-client cups-bsd printer-driver-cups-pdf
log "OK" "CUPS y printer-driver-cups-pdf instalados."

log "INFO" "=== Fase 2: Configuración de acceso TCP/IP (puerto 631) y compartición ==="
cp -a /etc/cups/cupsd.conf "/etc/cups/cupsd.conf.bak.$(date +%Y%m%d_%H%M%S)" 2>/dev/null || true

if [[ -f "${SCRIPT_DIR}/cupsd.conf.template" ]]; then
    install -m 0640 -o root -g lp "${SCRIPT_DIR}/cupsd.conf.template" /etc/cups/cupsd.conf
    log "OK" "Plantilla cupsd.conf.template instalada en /etc/cups/cupsd.conf."
fi

systemctl enable --now cups
systemctl restart cups
sleep 2

# Confirmar opciones de administración remota y compartición
cupsctl --remote-admin --remote-any --share-printers
systemctl restart cups
sleep 2

# Agregar administradores de soporte y usuario de la VM al grupo lpadmin
for admin_usr in aperez rnavarro "${SUDO_USER:-}"; do
    if [[ -n "${admin_usr}" ]] && id "${admin_usr}" >/dev/null 2>&1; then
        usermod -aG lpadmin "${admin_usr}"
        log "OK" "Usuario '${admin_usr}' agregado al grupo lpadmin."
    fi
done

log "INFO" "=== Fase 3: Localización del controlador PPD de CUPS-PDF ==="
PPD_MODEL="$(lpinfo -m | awk '/CUPS-PDF_opt\.ppd|CUPS-PDF\.ppd/{print $1; exit}' || true)"
if [[ -z "${PPD_MODEL}" ]]; then
    PPD_MODEL="$(lpinfo -m | awk 'tolower($0) ~ /pdf/ {print $1; exit}' || true)"
fi
if [[ -z "${PPD_MODEL}" ]]; then
    log "ERROR" "No se encontró un controlador PPD para CUPS-PDF."
    exit 1
fi
log "OK" "Controlador PPD detectado: ${PPD_MODEL}"

log "INFO" "=== Fase 4: Creación de colas de impresión con prioridades y compartición TCP/IP ==="

# Construir lista de usuarios permitidos para la cola prioritaria de Finanzas
USUARIOS_FIN="root,mgarcia,clopez,aperez,rnavarro"
if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
    USUARIOS_FIN="${USUARIOS_FIN},${SUDO_USER}"
fi

# 1. Cola Alta Prioridad — Finanzas (prioridad 90)
lpadmin -p Impresora_Finanzas_Alta -E \
    -v "cups-pdf:/" \
    -m "${PPD_MODEL}" \
    -D "Impresora Prioritaria Finanzas (Virtual PDF)" \
    -L "Piso 2 - Departamento Finanzas" \
    -o printer-is-shared=true \
    -o job-priority-default=90 \
    -u "allow:${USUARIOS_FIN}"

# 2. Cola Prioridad Media — Operaciones (prioridad 50)
lpadmin -p Impresora_Operaciones_Media -E \
    -v "cups-pdf:/" \
    -m "${PPD_MODEL}" \
    -D "Impresora Logistica Operaciones (Virtual PDF)" \
    -L "Planta Baja - Almacen Operaciones" \
    -o printer-is-shared=true \
    -o job-priority-default=50

# 3. Cola Prioridad Baja — Uso General (prioridad 20, impresora por defecto)
lpadmin -p Impresora_General_Baja -E \
    -v "cups-pdf:/" \
    -m "${PPD_MODEL}" \
    -D "Impresora General Compartida NovaTech (Virtual PDF)" \
    -L "Area Comun - Recepcion" \
    -o printer-is-shared=true \
    -o job-priority-default=20

lpadmin -d Impresora_General_Baja
log "OK" "3 colas de impresión configuradas y compartidas vía IPP/TCP-IP."

log "INFO" "=== Fase 5: Demostración de prioridades en cola (pausa -> encolado -> reanudación) ==="
# Pausamos temporalmente la cola general para evidenciar cómo se ordenan trabajos con distinta prioridad
cupsdisable Impresora_General_Baja

printf "Documento de prueba BAJA prioridad (q=20)\nNovaTech - Reporte rutinario\nFecha: %s\n" "$(date)" > /tmp/trabajo_baja.txt
printf "Documento de prueba ALTA prioridad (q=95)\nNovaTech - Cierre urgente Finanzas\nFecha: %s\n" "$(date)" > /tmp/trabajo_alta.txt

lp -d Impresora_General_Baja -q 20 -t "Reporte_Rutinario_P20" /tmp/trabajo_baja.txt | tee -a "${LOG_FILE}"
lp -d Impresora_General_Baja -q 95 -t "Cierre_Urgente_P95"    /tmp/trabajo_alta.txt | tee -a "${LOG_FILE}"

log "INFO" "Cola pausada mostrando trabajos pendientes (lpstat -o / lpq):"
lpstat -o | tee -a "${LOG_FILE}"
lpq -P Impresora_General_Baja | tee -a "${LOG_FILE}"

# Reanudar la cola para procesar e imprimir los PDFs
cupsenable Impresora_General_Baja
sleep 3
log "OK" "Cola reanudada y trabajos procesados hacia PDF."

log "INFO" "Archivos PDF generados por CUPS-PDF:"
find /var/spool/cups-pdf /root/PDF -maxdepth 2 -name "*.pdf" -ls 2>/dev/null | tee -a "${LOG_FILE}" || true

IP_SRV="$(hostname -I | awk '{print $1}')"
echo ""
echo "=============================================================================="
echo "Servidor de impresión CUPS configurado correctamente."
echo "Interfaz Web CUPS: https://${IP_SRV}:631"
echo "URLs IPP (TCP/IP) para agregar desde Windows:"
echo "  http://${IP_SRV}:631/printers/Impresora_Finanzas_Alta"
echo "  http://${IP_SRV}:631/printers/Impresora_Operaciones_Media"
echo "  http://${IP_SRV}:631/printers/Impresora_General_Baja"
echo "=============================================================================="
