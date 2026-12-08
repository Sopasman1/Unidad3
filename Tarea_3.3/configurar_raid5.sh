#!/usr/bin/env bash
# ==============================================================================
# Script: configurar_raid5.sh
# Descripción: Crea un arreglo RAID 5 por software (/dev/md0) con mdadm en
#              Ubuntu Server 24.04 LTS usando 3 discos virtuales de VMware,
#              formatea en ext4, configura persistencia en /etc/mdadm/mdadm.conf
#              y /etc/fstab, y crea la estructura de directorios NAS en
#              /srv/nas_raid5.
#
# Uso:
#   sudo ./configurar_raid5.sh /dev/sdd /dev/sde /dev/sdf
#   (Si no se pasan argumentos, usa por defecto /dev/sdd /dev/sde /dev/sdf)
# ==============================================================================

set -euo pipefail

DISCO1="${1:-/dev/sdd}"
DISCO2="${2:-/dev/sde}"
DISCO3="${3:-/dev/sdf}"
ARRAY_DEV="/dev/md0"
PUNTO_MONTAJE="/srv/nas_raid5"
LOG_FILE="/var/log/raid5_setup.log"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$1] ${*:2}" | tee -a "${LOG_FILE}"
}

if [[ "${EUID}" -ne 0 ]]; then
    echo "ERROR: Ejecute este script como root (sudo)." >&2
    exit 1
fi

touch "${LOG_FILE}"

validar_discos() {
    log "INFO" "=== Fase 1: Validación de seguridad de discos (${DISCO1}, ${DISCO2}, ${DISCO3}) ==="
    local disco_raiz
    disco_raiz="$(lsblk -no pkname "$(findmnt -n -o SOURCE /)" 2>/dev/null || true)"

    for d in "${DISCO1}" "${DISCO2}" "${DISCO3}"; do
        if [[ ! -b "${d}" ]]; then
            log "ERROR" "El disco ${d} no existe. Agregue 3+1 discos virtuales en VMware y verifique con 'lsblk'."
            exit 1
        fi
        if [[ "/dev/${disco_raiz}" == "${d}" ]]; then
            log "ERROR" "SEGURIDAD: ${d} contiene el sistema operativo raíz (/). Operación abortada."
            exit 1
        fi
        if lsblk -no MOUNTPOINT "${d}" | grep -qE '\S'; then
            log "ERROR" "SEGURIDAD: ${d} tiene particiones montadas actualmente. Verifique con 'lsblk'."
            exit 1
        fi
    done

    if [[ "${DISCO1}" == "${DISCO2}" || "${DISCO1}" == "${DISCO3}" || "${DISCO2}" == "${DISCO3}" ]]; then
        log "ERROR" "Los tres dispositivos deben ser distintos."
        exit 1
    fi
    log "OK" "Validación de discos completada sin conflictos."
}

instalar_mdadm() {
    log "INFO" "=== Fase 2: Instalación de mdadm ==="
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y mdadm
    log "OK" "mdadm instalado correctamente."
}

crear_raid5() {
    log "INFO" "=== Fase 3: Creación del arreglo RAID 5 (${ARRAY_DEV}) ==="

    if [[ -b "${ARRAY_DEV}" ]]; then
        log "WARN" "El arreglo ${ARRAY_DEV} ya existe. Se omitirá la creación."
        return 0
    fi

    # Limpiar posibles superbloques previos
    for d in "${DISCO1}" "${DISCO2}" "${DISCO3}"; do
        mdadm --zero-superblock "${d}" 2>/dev/null || true
    done

    mdadm --create --verbose "${ARRAY_DEV}" \
        --level=5 \
        --raid-devices=3 \
        "${DISCO1}" "${DISCO2}" "${DISCO3}" \
        --run

    log "INFO" "Esperando finalización de sincronización inicial del RAID 5..."
    while grep -qE 'resync|recovery' /proc/mdstat; do
        grep -A2 '^md0' /proc/mdstat | tee -a "${LOG_FILE}"
        sleep 2
    done

    log "OK" "Arreglo RAID 5 ${ARRAY_DEV} creado y sincronizado."
    cat /proc/mdstat | tee -a "${LOG_FILE}"
}

formatear_y_montar() {
    log "INFO" "=== Fase 4: Formateo ext4 y montaje persistente en ${PUNTO_MONTAJE} ==="

    if ! blkid "${ARRAY_DEV}" | grep -q 'TYPE="ext4"'; then
        mkfs.ext4 -F -L "RAID5_NAS" "${ARRAY_DEV}"
        log "OK" "Sistema de archivos ext4 creado en ${ARRAY_DEV}."
    else
        log "INFO" "${ARRAY_DEV} ya cuenta con sistema de archivos ext4."
    fi

    mkdir -p "${PUNTO_MONTAJE}"

    # Guardar configuración del RAID en /etc/mdadm/mdadm.conf
    cp -a /etc/mdadm/mdadm.conf "/etc/mdadm/mdadm.conf.bak.$(date +%Y%m%d_%H%M%S)" 2>/dev/null || true
    sed -i '/^ARRAY \/dev\/md\/0\|^ARRAY \/dev\/md0/d' /etc/mdadm/mdadm.conf
    mdadm --detail --scan | grep -E "md0|md/0" >> /etc/mdadm/mdadm.conf
    update-initramfs -u
    log "OK" "Configuración persistida en /etc/mdadm/mdadm.conf e initramfs actualizado."

    # Registrar montaje por UUID en /etc/fstab
    local uuid
    uuid="$(blkid -s UUID -o value "${ARRAY_DEV}")"
    if grep -q "${PUNTO_MONTAJE}" /etc/fstab; then
        sed -i "\|[[:space:]]${PUNTO_MONTAJE}[[:space:]]|d" /etc/fstab
    fi
    echo "UUID=${uuid}  ${PUNTO_MONTAJE}  ext4  defaults,nofail  0  2" >> /etc/fstab

    systemctl daemon-reload
    mountpoint -q "${PUNTO_MONTAJE}" || mount "${PUNTO_MONTAJE}"
    log "OK" "${ARRAY_DEV} (UUID=${uuid}) montado en ${PUNTO_MONTAJE}."
}

crear_estructura_nas() {
    log "INFO" "=== Fase 5: Creación de carpetas compartidas sobre el volumen RAID 5 ==="
    mkdir -p "${PUNTO_MONTAJE}"/{compartido,finanzas_nas,operaciones_nas,sistemas_nas}
    chmod 755 "${PUNTO_MONTAJE}"

    # Aplicar grupos de la Tarea 3.1 si existen
    chmod 2775 "${PUNTO_MONTAJE}/compartido"
    getent group sistemas    >/dev/null && chown root:sistemas    "${PUNTO_MONTAJE}/compartido"

    if getent group finanzas >/dev/null; then
        chown root:finanzas "${PUNTO_MONTAJE}/finanzas_nas"
        chmod 2770 "${PUNTO_MONTAJE}/finanzas_nas"
    fi
    if getent group operaciones >/dev/null; then
        chown root:operaciones "${PUNTO_MONTAJE}/operaciones_nas"
        chmod 2770 "${PUNTO_MONTAJE}/operaciones_nas"
    fi
    if getent group sistemas >/dev/null; then
        chown root:sistemas "${PUNTO_MONTAJE}/sistemas_nas"
        chmod 2770 "${PUNTO_MONTAJE}/sistemas_nas"
    fi

    # Archivo semilla para pruebas de integridad ante fallo de disco
    cat <<EOF > "${PUNTO_MONTAJE}/compartido/integridad_raid.txt"
NovaTech S.A. de C.V. - Archivo de Verificacion de Integridad RAID 5
Volumen: ${ARRAY_DEV} montado en ${PUNTO_MONTAJE}
Fecha de creacion: $(date '+%Y-%m-%d %H:%M:%S')
EOF
    chmod 664 "${PUNTO_MONTAJE}/compartido/integridad_raid.txt"

    log "OK" "Estructura NAS creada en ${PUNTO_MONTAJE}."
}

# --- Ejecución principal ---
validar_discos
instalar_mdadm
crear_raid5
formatear_y_montar
crear_estructura_nas

echo ""
echo "=============================================================================="
echo "RAID 5 configurado y montado exitosamente en ${PUNTO_MONTAJE}."
echo "Verifique el detalle con: sudo mdadm --detail ${ARRAY_DEV}"
echo "=============================================================================="
