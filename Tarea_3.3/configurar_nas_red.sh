#!/usr/bin/env bash
# ==============================================================================
# Script: configurar_nas_red.sh
# Descripción: Instala y configura los servicios de red Samba (SMB/CIFS) y NFS
#              sobre el volumen RAID 5 (/srv/nas_raid5), registra usuarios de
#              NovaTech en Samba, valida sintaxis y realiza una prueba de
#              montaje NFS local en /mnt/prueba_nfs.
#
# Uso:         sudo ./configurar_nas_red.sh [password_samba_inicial]
# ==============================================================================

set -euo pipefail

PASS_SAMBA="${1:-NovaNas#2026}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_FILE="/var/log/nas_red_setup.log"
USUARIOS_SAMBA=(aperez rnavarro mgarcia clopez jramirez amendoza)

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$1] ${*:2}" | tee -a "${LOG_FILE}"
}

if [[ "${EUID}" -ne 0 ]]; then
    echo "ERROR: Ejecute este script como root (sudo)." >&2
    exit 1
fi

if ! mountpoint -q /srv/nas_raid5; then
    echo "ERROR: /srv/nas_raid5 no está montado. Ejecute primero configurar_raid5.sh." >&2
    exit 1
fi

touch "${LOG_FILE}"

log "INFO" "=== Fase 1: Instalación de Samba y NFS Server ==="
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y samba smbclient nfs-kernel-server nfs-common
log "OK" "Paquetes Samba y NFS instalados."

log "INFO" "=== Fase 2: Configuración de Samba (/etc/samba/smb.conf) ==="
if [[ ! -f "${SCRIPT_DIR}/smb.conf" ]]; then
    log "ERROR" "No se encontró ${SCRIPT_DIR}/smb.conf."
    exit 1
fi

cp -a /etc/samba/smb.conf "/etc/samba/smb.conf.bak.$(date +%Y%m%d_%H%M%S)" 2>/dev/null || true
install -m 0644 -o root -g root "${SCRIPT_DIR}/smb.conf" /etc/samba/smb.conf

# Validar sintaxis de smb.conf con testparm
testparm -s >/dev/null
log "OK" "Sintaxis de /etc/samba/smb.conf validada con testparm."

# Habilitar usuarios departamentales en base de datos Samba
for u in "${USUARIOS_SAMBA[@]}"; do
    if id "${u}" >/dev/null 2>&1; then
        printf "%s\n%s\n" "${PASS_SAMBA}" "${PASS_SAMBA}" | smbpasswd -s -a "${u}"
        smbpasswd -e "${u}" >/dev/null
        log "OK" "Usuario Samba '${u}' habilitado."
    else
        log "WARN" "El usuario Linux '${u}' no existe (ejecute Tarea 3.1 si desea incluirlo)."
    fi
done

systemctl enable --now smbd nmbd
systemctl restart smbd nmbd
log "OK" "Servicios smbd y nmbd activos."

log "INFO" "=== Fase 3: Configuración de NFS (/etc/exports) ==="
if [[ ! -f "${SCRIPT_DIR}/exports" ]]; then
    log "ERROR" "No se encontró ${SCRIPT_DIR}/exports."
    exit 1
fi

cp -a /etc/exports "/etc/exports.bak.$(date +%Y%m%d_%H%M%S)" 2>/dev/null || true
install -m 0644 -o root -g root "${SCRIPT_DIR}/exports" /etc/exports

exportfs -rav | tee -a "${LOG_FILE}"
systemctl enable --now nfs-kernel-server
systemctl restart nfs-kernel-server
log "OK" "Exportaciones NFS aplicadas y servicio nfs-kernel-server activo."

log "INFO" "=== Fase 4: Reglas de firewall UFW (solo si UFW está activo) ==="
if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
    ufw allow Samba
    ufw allow from 192.168.0.0/16 to any port nfs
    ufw allow 631/tcp
    log "OK" "Reglas UFW habilitadas para Samba, NFS y CUPS."
else
    log "INFO" "UFW inactivo; no fue necesario modificar reglas."
fi

log "INFO" "=== Fase 5: Prueba de montaje NFS local en /mnt/prueba_nfs ==="
mkdir -p /mnt/prueba_nfs
mountpoint -q /mnt/prueba_nfs && umount /mnt/prueba_nfs
mount -t nfs 127.0.0.1:/srv/nas_raid5/compartido /mnt/prueba_nfs
ls -la /mnt/prueba_nfs | tee -a "${LOG_FILE}"
log "OK" "Montaje NFS probado exitosamente en /mnt/prueba_nfs."

IP_SRV="$(hostname -I | awk '{print $1}')"
echo ""
echo "=============================================================================="
echo "NAS de red (Samba + NFS) configurado correctamente."
echo "Acceso desde Windows Explorer:"
echo "  \\\\${IP_SRV}\\NAS_Compartido   (usuario: aperez o mgarcia | pass: ${PASS_SAMBA})"
echo "  \\\\${IP_SRV}\\NAS_Finanzas     (usuario: mgarcia)"
echo "Verificación NFS:"
echo "  showmount -e ${IP_SRV}"
echo "=============================================================================="
