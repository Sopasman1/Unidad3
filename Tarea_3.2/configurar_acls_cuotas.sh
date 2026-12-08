#!/usr/bin/env bash
# ==============================================================================
# Script: configurar_acls_cuotas.sh
# Descripción: Prepara los volúmenes de datos (/srv/departamentos) y respaldos
#              (/mnt/respaldos) en Ubuntu Server 24.04 LTS, configura permisos
#              POSIX avanzados (SGID, Sticky Bit), ACLs con herencia y cuotas
#              de disco por usuario y grupo.
#
# Requisitos:
#   - Haber ejecutado previamente la Tarea 3.1 (usuarios y grupos creados).
#   - Dos discos virtuales adicionales en VMware (por defecto /dev/sdb y /dev/sdc).
#
# Uso:
#   Modo completo (formatea discos nuevos):
#     sudo ./configurar_acls_cuotas.sh --formatear --disco-datos /dev/sdb --disco-backup /dev/sdc
#   Solo reaplicar ACLs y cuotas (si los discos ya están montados):
#     sudo ./configurar_acls_cuotas.sh
# ==============================================================================

set -euo pipefail

DISCO_DATOS="/dev/sdb"
DISCO_BACKUP="/dev/sdc"
PUNTO_DATOS="/srv/departamentos"
PUNTO_BACKUP="/mnt/respaldos"
FORMATEAR=false
LOG_FILE="/var/log/configurar_acls_cuotas.log"

log() {
    local nivel="$1"
    shift
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [${nivel}] $*" | tee -a "${LOG_FILE}"
}

mostrar_ayuda() {
    cat <<EOF
Uso: sudo $0 [OPCIONES]

Opciones:
  --formatear                 Crea tabla GPT, partición ext4 y añade entradas en /etc/fstab.
  --disco-datos <dev>         Disco para /srv/departamentos (default: /dev/sdb).
  --disco-backup <dev>        Disco para /mnt/respaldos (default: /dev/sdc).
  -h, --help                  Muestra esta ayuda.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --formatear) FORMATEAR=true; shift ;;
        --disco-datos) DISCO_DATOS="${2:-}"; shift 2 ;;
        --disco-backup) DISCO_BACKUP="${2:-}"; shift 2 ;;
        -h|--help) mostrar_ayuda; exit 0 ;;
        *) echo "Opción no reconocida: $1" >&2; mostrar_ayuda; exit 1 ;;
    esac
done

if [[ "${EUID}" -ne 0 ]]; then
    echo "ERROR: Ejecute este script como root (sudo)." >&2
    exit 1
fi

mkdir -p "$(dirname "${LOG_FILE}")"
touch "${LOG_FILE}"

instalar_paquetes() {
    log "INFO" "=== Fase 1: Instalación de herramientas (acl, quota, parted, rsync) ==="
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y acl quota quotatool parted rsync

    # Verificar soporte de módulo quota_v2 en el kernel
    if ! modprobe quota_v2 2>/dev/null; then
        log "WARN" "Módulo quota_v2 no disponible; intentando instalar linux-modules-extra-$(uname -r)..."
        DEBIAN_FRONTEND=noninteractive apt-get install -y "linux-modules-extra-$(uname -r)" || true
        modprobe quota_v2 || log "WARN" "Verifique soporte de cuotas del kernel con 'grep QUOTA /boot/config-$(uname -r)'."
    else
        log "OK" "Módulo de kernel quota_v2 cargado correctamente."
    fi
}

preparar_disco() {
    local disco="$1"
    local punto_montaje="$2"
    local opciones_mount="$3"
    local etiqueta="$4"

    if [[ ! -b "${disco}" ]]; then
        log "ERROR" "El dispositivo de bloque ${disco} no existe. Agregue el disco virtual en VMware y verifique con lsblk."
        exit 1
    fi

    # Seguridad: impedir formatear el disco donde reside /
    local disco_raiz
    disco_raiz="$(lsblk -no pkname "$(findmnt -n -o SOURCE /)" 2>/dev/null || true)"
    if [[ "/dev/${disco_raiz}" == "${disco}" ]]; then
        log "ERROR" "SEGURIDAD: ${disco} contiene el sistema raíz (/). Operación abortada."
        exit 1
    fi

    local particion="${disco}1"
    if [[ "${FORMATEAR}" == true ]]; then
        if mount | grep -q "^${particion} "; then
            log "INFO" "Desmontando ${particion} antes de formatear..."
            umount "${particion}"
        fi
        log "INFO" "Creando tabla GPT y partición ext4 (${etiqueta}) en ${disco}..."
        parted -s "${disco}" mklabel gpt
        parted -s "${disco}" mkpart primary ext4 0% 100%
        partprobe "${disco}"
        sleep 2
        mkfs.ext4 -F -L "${etiqueta}" "${particion}"
        log "OK" "Partición ${particion} formateada en ext4 (etiqueta: ${etiqueta})."
    fi

    mkdir -p "${punto_montaje}"

    local uuid
    uuid="$(blkid -s UUID -o value "${particion}")"
    if [[ -z "${uuid}" ]]; then
        log "ERROR" "No se pudo obtener el UUID de ${particion}. Use --formatear si el disco es nuevo."
        exit 1
    fi

    # Actualizar /etc/fstab de manera idempotente
    if grep -q "${punto_montaje}" /etc/fstab; then
        sed -i "\|[[:space:]]${punto_montaje}[[:space:]]|d" /etc/fstab
    fi
    echo "UUID=${uuid}  ${punto_montaje}  ext4  ${opciones_mount}  0  2" >> /etc/fstab

    systemctl daemon-reload
    if mountpoint -q "${punto_montaje}"; then
        mount -o remount "${punto_montaje}"
    else
        mount "${punto_montaje}"
    fi
    log "OK" "Volumen ${particion} (UUID=${uuid}) montado en ${punto_montaje} con opciones '${opciones_mount}'."
}

configurar_posix_y_acls() {
    log "INFO" "=== Fase 3: Estructura departamental, permisos POSIX (SGID/Sticky) y ACLs ==="

    # Verificar que existan los grupos de la Tarea 3.1
    for grp in sistemas finanzas operaciones auditores respaldos; do
        if ! getent group "${grp}" >/dev/null 2>&1; then
            log "ERROR" "Falta el grupo '${grp}'. Ejecute primero alta_usuarios.sh de la Tarea 3.1."
            exit 1
        fi
    done

    mkdir -p "${PUNTO_DATOS}"/{sistemas,finanzas,operaciones,intercambio,proyectos_mixtos}
    chmod 755 "${PUNTO_DATOS}"

    # 1. Departamento Sistemas: SGID (2770) + ACL lectura para auditores y respaldos (con herencia)
    chown root:sistemas "${PUNTO_DATOS}/sistemas"
    chmod 2770 "${PUNTO_DATOS}/sistemas"
    setfacl -b "${PUNTO_DATOS}/sistemas"
    setfacl -m g:sistemas:rwx,g:auditores:r-x,g:respaldos:r-x,o::--- "${PUNTO_DATOS}/sistemas"
    setfacl -d -m g:sistemas:rwx,g:auditores:r-x,g:respaldos:r-x,o::--- "${PUNTO_DATOS}/sistemas"

    # 2. Departamento Finanzas: SGID (2770) + ACL lectura para auditores/respaldos + control explícito a mgarcia
    chown root:finanzas "${PUNTO_DATOS}/finanzas"
    chmod 2770 "${PUNTO_DATOS}/finanzas"
    setfacl -b "${PUNTO_DATOS}/finanzas"
    setfacl -m g:finanzas:rwx,g:auditores:r-x,g:respaldos:r-x,o::--- "${PUNTO_DATOS}/finanzas"
    setfacl -d -m g:finanzas:rwx,g:auditores:r-x,g:respaldos:r-x,o::--- "${PUNTO_DATOS}/finanzas"

    # 3. Departamento Operaciones: SGID (2770) + ACL de usuario específico para aperez (soporte técnico)
    chown root:operaciones "${PUNTO_DATOS}/operaciones"
    chmod 2770 "${PUNTO_DATOS}/operaciones"
    setfacl -b "${PUNTO_DATOS}/operaciones"
    setfacl -m g:operaciones:rwx,u:aperez:rwx,g:auditores:r-x,g:respaldos:r-x,o::--- "${PUNTO_DATOS}/operaciones"
    setfacl -d -m g:operaciones:rwx,u:aperez:rwx,g:auditores:r-x,g:respaldos:r-x,o::--- "${PUNTO_DATOS}/operaciones"

    # 4. Carpeta de Intercambio General: Sticky Bit (1777) -> todos escriben, solo el dueño borra lo suyo
    chown root:root "${PUNTO_DATOS}/intercambio"
    chmod 1777 "${PUNTO_DATOS}/intercambio"
    setfacl -b "${PUNTO_DATOS}/intercambio"

    # 5. Proyectos Mixtos: SGID + Sticky Bit (3770) + ACLs heredables multi-departamento
    chown root:operaciones "${PUNTO_DATOS}/proyectos_mixtos"
    chmod 3770 "${PUNTO_DATOS}/proyectos_mixtos"
    setfacl -b "${PUNTO_DATOS}/proyectos_mixtos"
    setfacl -m g:operaciones:rwx,g:finanzas:rwx,g:sistemas:rwx,g:auditores:r-x,g:respaldos:r-x,o::--- "${PUNTO_DATOS}/proyectos_mixtos"
    setfacl -d -m g:operaciones:rwx,g:finanzas:rwx,g:sistemas:rwx,g:auditores:r-x,g:respaldos:r-x,o::--- "${PUNTO_DATOS}/proyectos_mixtos"

    # Crear documentos semilla para pruebas de respaldo y restauración
    cat <<EOF > "${PUNTO_DATOS}/finanzas/presupuesto_2026.txt"
NovaTech S.A. de C.V. - Reporte Financiero Base 2026
Responsable: Maria Garcia (mgarcia)
Estado: Confidencial - Finanzas y Auditoria
EOF
    chown mgarcia:finanzas "${PUNTO_DATOS}/finanzas/presupuesto_2026.txt"

    cat <<EOF > "${PUNTO_DATOS}/operaciones/inventario_inicial.txt"
NovaTech S.A. de C.V. - Inventario Logistico
Responsable: Jorge Ramirez (jramirez)
Almacen Central: Activo
EOF
    chown jramirez:operaciones "${PUNTO_DATOS}/operaciones/inventario_inicial.txt"

    cat <<EOF > "${PUNTO_DATOS}/sistemas/politicas_servidor.txt"
NovaTech S.A. de C.V. - Bitacora de Configuracion del Servidor
Responsable: Ana Perez (aperez)
EOF
    chown aperez:sistemas "${PUNTO_DATOS}/sistemas/politicas_servidor.txt"

    log "OK" "Directorios departamentales, bits SGID/Sticky, ACLs heredables y archivos base creados."
}

configurar_cuotas() {
    log "INFO" "=== Fase 4: Activación y asignación de cuotas de disco (usuario y grupo) ==="

    # Desactivar temporalmente si ya estaban activas para regenerar archivos aquota
    quotaoff -ug "${PUNTO_DATOS}" 2>/dev/null || true
    quotacheck -cugmf "${PUNTO_DATOS}"
    quotaon -ugv "${PUNTO_DATOS}"

    # Periodo de gracia de 7 días (604800 segundos) para bloques e inodos
    setquota -t 604800 604800 "${PUNTO_DATOS}"

    # Cuotas por usuario (bloques en KiB: 1 MB = 1024 KiB)
    # Analistas / operadores: Soft 50 MB / Hard 70 MB (fácil de probar con dd)
    for usr in clopez amendoza; do
        id "${usr}" >/dev/null 2>&1 && setquota -u "${usr}" 51200 71680 500 700 "${PUNTO_DATOS}"
    done

    # Gerentes / Jefes: Soft 150 MB / Hard 200 MB
    for usr in mgarcia jramirez; do
        id "${usr}" >/dev/null 2>&1 && setquota -u "${usr}" 153600 204800 1500 2000 "${PUNTO_DATOS}"
    done

    # Sistemas: Soft 250 MB / Hard 300 MB
    for usr in aperez rnavarro; do
        id "${usr}" >/dev/null 2>&1 && setquota -u "${usr}" 256000 307200 2500 3000 "${PUNTO_DATOS}"
    done

    # Cuotas por grupo departamental
    setquota -g finanzas    307200 409600 3000 4000 "${PUNTO_DATOS}"
    setquota -g operaciones 307200 409600 3000 4000 "${PUNTO_DATOS}"
    setquota -g sistemas    512000 614400 5000 6000 "${PUNTO_DATOS}"

    log "OK" "Cuotas de disco aplicadas a usuarios y grupos en ${PUNTO_DATOS}."
}

# --- Ejecución principal ---
instalar_paquetes
log "INFO" "=== Fase 2: Preparación y montaje de volúmenes ==="
preparar_disco "${DISCO_DATOS}"  "${PUNTO_DATOS}"  "defaults,acl,usrquota,grpquota" "DATOS_DEPTO"
preparar_disco "${DISCO_BACKUP}" "${PUNTO_BACKUP}" "defaults,noatime"               "RESPALDOS_SRV"
configurar_posix_y_acls
configurar_cuotas

echo ""
echo "=============================================================================="
echo "Almacenamiento, ACLs y cuotas configurados correctamente."
echo "Verifique con: sudo repquota -aug  y  getfacl /srv/departamentos/*"
echo "=============================================================================="
