#!/usr/bin/env bash
# ==============================================================================
# Script: aplicar_politicas.sh
# Descripción: Aplica restricciones de seguridad en Ubuntu Server 24.04 LTS:
#              1. Control granular de sudoers (/etc/sudoers.d/) validado con visudo.
#              2. Bloqueo por intentos fallidos mediante pam_faillock
#                 (3 intentos fallidos -> bloqueo de 10 minutos).
#              3. Horarios de acceso por departamento/rol mediante pam_time
#                 (/etc/security/time.conf) en sshd y login.
#
# Seguridad:   Genera respaldo automático de /etc/pam.d y /etc/security antes
#              de realizar cambios. Script idempotente (puede ejecutarse varias veces).
# Uso:         sudo ./aplicar_politicas.sh [ruta_csv]
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CSV_FILE="${1:-${SCRIPT_DIR}/usuarios.csv}"
LOG_FILE="/var/log/gestion_usuarios.log"
BACKUP_ROOT="/var/backups/politicas_seguridad_$(date '+%Y%m%d_%H%M%S')"

log() {
    local nivel="$1"
    shift
    local timestamp
    timestamp="$(date '+%Y-%m-%d %H:%M:%S')"
    echo "[${timestamp}] [${nivel}] $*" | tee -a "${LOG_FILE}"
}

verificar_root() {
    if [[ "${EUID}" -ne 0 ]]; then
        echo "ERROR: Este script debe ejecutarse con privilegios de root (use sudo)." >&2
        exit 1
    fi
}

respaldar_configuracion() {
    log "INFO" "=== Fase 0: Respaldo preventivo de configuración en ${BACKUP_ROOT} ==="
    mkdir -p "${BACKUP_ROOT}"
    chmod 700 "${BACKUP_ROOT}"
    cp -a /etc/pam.d "${BACKUP_ROOT}/pam.d"
    cp -a /etc/security/time.conf "${BACKUP_ROOT}/time.conf" 2>/dev/null || true
    cp -a /etc/security/faillock.conf "${BACKUP_ROOT}/faillock.conf" 2>/dev/null || true
    log "OK" "Respaldo preventivo completado."
}

instalar_sudoers_seguro() {
    local nombre_archivo="$1"
    local contenido="$2"
    local tmp_file
    tmp_file="$(mktemp)"

    printf "%s\n" "${contenido}" > "${tmp_file}"

    # Validación estricta con visudo antes de mover al directorio activo
    if visudo -cf "${tmp_file}" >/dev/null 2>&1; then
        install -m 0440 -o root -g root "${tmp_file}" "/etc/sudoers.d/${nombre_archivo}"
        rm -f "${tmp_file}"
        log "OK" "Regla /etc/sudoers.d/${nombre_archivo} validada e instalada correctamente."
    else
        log "ERROR" "Error de sintaxis en regla sudoers '${nombre_archivo}'. No se aplicó."
        visudo -cf "${tmp_file}" || true
        rm -f "${tmp_file}"
        exit 1
    fi
}

configurar_sudoers() {
    log "INFO" "=== Fase 1: Configuración de control de sudoers (principio de mínimo privilegio) ==="

    # 1. Auditoría y endurecimiento global de sudo
    instalar_sudoers_seguro "00-auditoria-sudo" '# Auditoría y políticas globales de sudo - Tarea 3.1
Defaults    use_pty
Defaults    logfile="/var/log/sudo.log"
Defaults    passwd_tries=3
Defaults    timestamp_timeout=5'

    # 2. Grupo Sistemas: administración de servicios, paquetes, usuarios y auditoría de bloqueos
    instalar_sudoers_seguro "10-sistemas" '# Privilegios delegados para el departamento de Sistemas
Cmnd_Alias CMD_SERVICIOS = /usr/bin/systemctl status *, /usr/bin/systemctl start *, /usr/bin/systemctl stop *, /usr/bin/systemctl restart *, /usr/bin/systemctl reload *, /usr/bin/journalctl *
Cmnd_Alias CMD_PAQUETES  = /usr/bin/apt update, /usr/bin/apt upgrade, /usr/bin/apt install *, /usr/bin/apt-get update, /usr/bin/apt-get install *
Cmnd_Alias CMD_USUARIOS  = /usr/sbin/useradd *, /usr/sbin/usermod *, /usr/sbin/userdel *, /usr/bin/chage *, /usr/sbin/faillock *

%sistemas ALL=(root) CMD_SERVICIOS, CMD_PAQUETES, CMD_USUARIOS'

    # 3. Rol Soporte Remoto: gestión limitada de servicios de red e impresión (preparado para Tarea 3.3)
    instalar_sudoers_seguro "20-soporte-remoto" '# Privilegios mínimos para rol soporte_remoto
Cmnd_Alias CMD_SOPORTE = /usr/bin/systemctl status *, /usr/bin/systemctl restart cups, /usr/bin/systemctl restart smbd, /usr/sbin/lpadmin *, /usr/sbin/cupsenable *, /usr/sbin/cupsdisable *

%soporte_remoto ALL=(root) CMD_SOPORTE'

    # 4. Rol Respaldos: ejecución controlada de tareas de respaldo (preparado para Tarea 3.2)
    instalar_sudoers_seguro "30-respaldos" '# Privilegios mínimos para operadores de respaldos
Cmnd_Alias CMD_RESPALDOS = /usr/local/sbin/backup.sh, /usr/bin/tar *, /usr/bin/rsync *

%respaldos ALL=(root) CMD_RESPALDOS'

    touch /var/log/sudo.log
    chmod 640 /var/log/sudo.log
    log "INFO" "Departamentos finanzas, operaciones y auditores quedan sin privilegios de sudo."
}

configurar_faillock() {
    log "INFO" "=== Fase 2: Política de bloqueo por intentos fallidos (pam_faillock) ==="

    # 1. Configurar parámetros en /etc/security/faillock.conf
    cat <<'EOF' > /etc/security/faillock.conf
# ==============================================================================
# Configuración de pam_faillock - Unidad 3 / Tarea 3.1
# Política: 3 intentos fallidos en 15 min -> bloqueo de cuenta por 10 min.
# ==============================================================================
dir = /var/run/faillock
audit
deny = 3
fail_interval = 900
unlock_time = 600
# Nota: 'even_deny_root' se mantiene desactivado para evitar lockout administrativo.
EOF
    chmod 644 /etc/security/faillock.conf
    log "OK" "Archivo /etc/security/faillock.conf configurado (deny=3, interval=900s, unlock=600s)."

    # 2. Crear perfiles oficiales de pam-auth-update para Ubuntu 24.04 LTS
    cat <<'EOF' > /usr/share/pam-configs/faillock_notify
Name: Notify on failed login attempts and check lock status
Default: yes
Priority: 1024
Auth-Type: Primary
Auth:
	requisite			pam_faillock.so preauth
Account-Type: Primary
Account:
	required			pam_faillock.so
EOF

    cat <<'EOF' > /usr/share/pam-configs/faillock
Name: Enforce failed login attempt counter
Default: yes
Priority: 0
Auth-Type: Primary
Auth:
	[default=die]			pam_faillock.so authfail
EOF

    DEBIAN_FRONTEND=noninteractive pam-auth-update --enable faillock_notify faillock
    log "OK" "Perfiles PAM de pam_faillock habilitados mediante pam-auth-update."
}

agregar_pam_time_a_servicio() {
    local archivo_pam="$1"
    if [[ ! -f "${archivo_pam}" ]]; then
        log "WARN" "No existe ${archivo_pam}, se omite."
        return 0
    fi

    if grep -Eq '^\s*account\s+required\s+pam_time\.so' "${archivo_pam}"; then
        log "INFO" "pam_time.so ya estaba habilitado en ${archivo_pam}."
    else
        # Insertar justo después de '@include common-account'
        if grep -q '^@include common-account' "${archivo_pam}"; then
            sed -i '/^@include common-account/a account    required     pam_time.so' "${archivo_pam}"
        else
            echo "account    required     pam_time.so" >> "${archivo_pam}"
        fi
        log "OK" "Habilitado pam_time.so en ${archivo_pam}."
    fi
}

configurar_horarios_acceso() {
    log "INFO" "=== Fase 3: Políticas de horarios de acceso (pam_time) ==="

    if [[ ! -f "${CSV_FILE}" ]]; then
        log "ERROR" "Se requiere ${CSV_FILE} para mapear usuarios por horario."
        exit 1
    fi

    # Construir listas de usuarios por horario (pam_time evalúa nombres de usuario, no grupos)
    local usuarios_sistemas usuarios_finanzas usuarios_operaciones usuarios_becarios
    usuarios_sistemas="$(python3 -c '
import csv, sys
with open(sys.argv[1], newline="", encoding="utf-8") as f:
    print("|".join(r["usuario"].strip() for r in csv.DictReader(f) if r["horario_clave"].strip() == "sistemas"))
' "${CSV_FILE}")"

    usuarios_finanzas="$(python3 -c '
import csv, sys
with open(sys.argv[1], newline="", encoding="utf-8") as f:
    print("|".join(r["usuario"].strip() for r in csv.DictReader(f) if r["horario_clave"].strip() == "finanzas"))
' "${CSV_FILE}")"

    usuarios_operaciones="$(python3 -c '
import csv, sys
with open(sys.argv[1], newline="", encoding="utf-8") as f:
    print("|".join(r["usuario"].strip() for r in csv.DictReader(f) if r["horario_clave"].strip() == "operaciones"))
' "${CSV_FILE}")"

    usuarios_becarios="$(python3 -c '
import csv, sys
with open(sys.argv[1], newline="", encoding="utf-8") as f:
    print("|".join(r["usuario"].strip() for r in csv.DictReader(f) if r["horario_clave"].strip() == "becarios"))
' "${CSV_FILE}")"

    local time_conf="/etc/security/time.conf"
    local inicio_marca="# >>> INICIO POLITICA HORARIOS TAREA 3.1 >>>"
    local fin_marca="# <<< FIN POLITICA HORARIOS TAREA 3.1 <<<"

    # Eliminar bloque previo si existe (idempotencia)
    if grep -qF "${inicio_marca}" "${time_conf}"; then
        sed -i "/${inicio_marca}/,/${fin_marca}/d" "${time_conf}"
    fi

    # Agregar reglas actualizadas
    {
        echo ""
        echo "${inicio_marca}"
        echo "# Formato: services;ttys;users;times"
        echo "# Nota: Las cuentas administrativas locales (root / admin de VM) no se restringen aquí."
        [[ -n "${usuarios_sistemas}" ]]    && echo "login|sshd;*;${usuarios_sistemas};Al0000-2400"
        [[ -n "${usuarios_finanzas}" ]]    && echo "login|sshd;*;${usuarios_finanzas};Wk0800-1800"
        [[ -n "${usuarios_operaciones}" ]] && echo "login|sshd;*;${usuarios_operaciones};MoTuWeThFrSa0600-2200"
        [[ -n "${usuarios_becarios}" ]]    && echo "login|sshd;*;${usuarios_becarios};Wk0900-1400"
        echo "${fin_marca}"
    } >> "${time_conf}"

    log "OK" "Reglas de horario escritas en ${time_conf}."

    # Activar pam_time solo en servicios interactivos de inicio de sesión (sshd y login)
    agregar_pam_time_a_servicio "/etc/pam.d/sshd"
    agregar_pam_time_a_servicio "/etc/pam.d/login"
}

# --- Ejecución principal ---
verificar_root
touch "${LOG_FILE}"
chmod 640 "${LOG_FILE}"

respaldar_configuracion
configurar_sudoers
configurar_faillock
configurar_horarios_acceso

echo ""
echo "=============================================================================="
echo "Políticas de seguridad aplicadas correctamente."
echo "Respaldo de archivos originales guardado en: ${BACKUP_ROOT}"
echo "IMPORTANTE: Mantenga esta sesión abierta y pruebe el acceso SSH en OTRA terminal"
echo "antes de cerrar su sesión actual."
echo "=============================================================================="
