# Unidad 3 — Tarea 3.1: Automatización de Administración de Usuarios, Grupos y Políticas de Acceso

Implementación automatizada en **Ubuntu Server 24.04 LTS** (VMware) para la gestión del ciclo de vida de usuarios, asignación de roles departamentales y aplicación de directivas de seguridad mediante **Bash**, **sudoers** y **PAM** (`pam_faillock` y `pam_time`).

---

## Estructura de archivos

| Archivo | Descripción |
| :--- | :--- |
| `usuarios.csv` | Catálogo de usuarios, grupos primarios/secundarios, contraseñas temporales, fechas de expiración y claves de horario. |
| `alta_usuarios.sh` | Crea grupos departamentales/transversales y provisiona cuentas desde `usuarios.csv` (home `750`, cambio forzado de contraseña, expiración y grupos secundarios). |
| `baja_usuarios.sh` | Realiza bajas seguras individuales o masivas (bloqueo, cierre de procesos, respaldo `.tar.gz` del `/home` y eliminación con auditoría). |
| `aplicar_politicas.sh` | Configura reglas granulares en `/etc/sudoers.d/` (validadas con `visudo`), bloqueo tras 3 intentos fallidos (`pam_faillock`) y horarios de acceso (`pam_time`). |
| `validar_tarea_3_1.sh` | Ejecuta una auditoría integral y guarda el reporte en `evidencia_validacion_3_1.txt`. |
| `Manual_Tecnico_Tarea_3_1.md` | Plantilla completa del Manual Técnico con diagramas, tablas de permisos, código documentado y guía de capturas para exportar a PDF. |

---

## Requisitos del entorno (VMware + Ubuntu Server 24.04 LTS)

1. Máquina virtual con **Ubuntu Server 24.04 LTS** (2 vCPU, 2 GB RAM, OpenSSH Server habilitado).
2. *(Recomendado para la parte GUI)* Instalar **Cockpit** para administrar y validar usuarios desde navegador web:
   ```bash
   sudo apt update && sudo apt install -y cockpit
   sudo systemctl enable --now cockpit.socket
   ```
   Acceso web: `https://<IP_DEL_SERVIDOR>:9090`
3. Tomar un **Snapshot** en VMware antes de ejecutar los scripts.

---

## Guía rápida de ejecución

Copia la carpeta `Tarea_3.1` al servidor (por ejemplo con `scp`) y ejecuta:

```bash
cd ~/Tarea_3.1
# Asegurar saltos de línea Unix (LF) y permisos de ejecución
sed -i 's/\r$//' *.sh usuarios.csv
chmod +x *.sh

# 1. Crear grupos y usuarios
sudo ./alta_usuarios.sh

# 2. Aplicar políticas de sudoers, faillock y horarios de acceso
sudo ./aplicar_politicas.sh

# 3. Generar reporte completo de validación
sudo ./validar_tarea_3_1.sh
```

---

## Pruebas recomendadas de validación

1. **Cambio forzado de contraseña temporal:**
   Inicia sesión por SSH con `mgarcia` (`ssh mgarcia@<IP_VM>`) usando `TempFin#2026`. El sistema obligará a establecer una nueva contraseña en el primer acceso.
2. **Control de `sudoers`:**
   * Verifica privilegios permitidos: `sudo -l -U aperez` vs `sudo -l -U mgarcia`.
   * Prueba un comando permitido (`sudo systemctl status ssh`) y uno denegado (`sudo cat /etc/shadow`) con `rnavarro`.
3. **Bloqueo por intentos fallidos (`pam_faillock`):**
   * Intenta iniciar sesión por SSH como `clopez` fallando la contraseña **3 veces consecutivas**.
   * Verifica el bloqueo desde la sesión administrativa:
     ```bash
     sudo faillock --user clopez
     ```
   * Para desbloquear manualmente tras la prueba:
     ```bash
     sudo faillock --user clopez --reset
     ```
4. **Horarios de acceso (`pam_time`):**
   * Prueba iniciar sesión como `bcastillo` fuera del horario L–V `09:00–14:00` (o ajusta temporalmente su rango en `/etc/security/time.conf` para provocar el rechazo inmediato y capturarlo en `/var/log/auth.log`).
5. **Baja segura con respaldo:**
   ```bash
   sudo ./baja_usuarios.sh -u bcastillo --dry-run
   sudo ./baja_usuarios.sh -u bcastillo
   ls -lh /var/backups/usuarios_baja/
   ```
