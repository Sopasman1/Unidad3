# Reporte Técnico — Unidad 3 / Tarea 3.2
## Permisos Avanzados, Cuotas de Disco y Política de Respaldos Automatizados

---

**Institución:** `[Nombre de tu institución]`  
**Materia:** Administración de Servidores / Sistemas Operativos  
**Unidad:** Unidad 3 — Gestión del Servidor  
**Actividad:** Tarea 3.2 — Permisos avanzados, cuotas de disco y política de respaldos automatizados  
**Alumno:** `[Tu nombre completo]`  
**Matrícula:** `[Tu matrícula]`  
**Docente:** `[Nombre del docente]`  
**Fecha:** `[DD/MM/AAAA]`  
**Repositorio GitHub:** `https://github.com/[tu-usuario]/[tu-repo]/tree/main/Unidad_3/Tarea_3.2`

---

## 1. Introducción y Arquitectura de Almacenamiento

Dando continuidad a la infraestructura de **NovaTech S.A. de C.V.** sobre **Ubuntu Server 24.04 LTS** en VMware, en esta práctica se implementan controles avanzados sobre el sistema de archivos `ext4` (bits especiales SGID/Sticky y ACLs heredables), cuotas de disco por usuario y grupo para prevenir agotamiento de almacenamiento, y una política formal de respaldos automatizados con verificación criptográfica y restauración probada.

### 1.1 Diagrama de arquitectura de volúmenes y flujo de respaldos

```mermaid
flowchart LR
    D1["Disco 1 (/dev/sda)<br/>20 GB — Sistema Operativo"]
    D2["Disco 2 (/dev/sdb1)<br/>2 GB ext4<br/>/srv/departamentos<br/>(acl, usrquota, grpquota)"]
    D3["Disco 3 (/dev/sdc1)<br/>2 GB ext4<br/>/mnt/respaldos<br/>(Medio secundario)"]

    CRON["Cron (/etc/cron.d/respaldos_novatech)<br/>Full Dom 02:00 | Incr L-S 02:00 | Diff Mie 14:00"]
    SCRIPT["backup.sh<br/>tar --acls --listed-incremental<br/>+ SHA256 + Rotacion"]
    LOGS["/var/log/respaldos/<br/>Logs de verificacion"]
    REMOTO["Servidor Remoto (Opcional)<br/>rsync sobre SSH"]

    CRON --> SCRIPT
    D2 -->|"Lectura de datos + ACLs"| SCRIPT
    SCRIPT -->|"Escritura .tar.gz + .sha256"| D3
    SCRIPT --> LOGS
    D3 -.->|"Copia externa (3-2-1)"| REMOTO
```

---

## 2. Diseño de Permisos POSIX Avanzados y ACLs

### 2.1 Estructura de directorios y permisos aplicados en `/srv/departamentos`

| Directorio | Propietario : Grupo | Permisos Octales | Bits Especiales | ACLs de Acceso y Herencia (`default:`) | Propósito |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `/srv/departamentos/sistemas` | `root:sistemas` | `2770` (`rwxrws---`) | **SGID** | `g:sistemas:rwx`, `g:auditores:r-x`, `g:respaldos:r-x`, `o::---` | Documentación técnica; todo archivo nuevo hereda grupo `sistemas`. |
| `/srv/departamentos/finanzas` | `root:finanzas` | `2770` (`rwxrws---`) | **SGID** | `g:finanzas:rwx`, `g:auditores:r-x`, `g:respaldos:r-x`, `o::---` | Información financiera aislada con acceso de auditoría en solo lectura. |
| `/srv/departamentos/operaciones` | `root:operaciones` | `2770` (`rwxrws---`) | **SGID** | `g:operaciones:rwx`, `u:aperez:rwx`, `g:auditores:r-x`, `g:respaldos:r-x` | Logística con acceso puntual por usuario ACL a `aperez` (soporte). |
| `/srv/departamentos/intercambio` | `root:root` | `1777` (`rwxrwxrwt`) | **Sticky Bit** | POSIX estándar | Carpeta común donde todos depositan archivos pero solo el dueño puede borrarlos. |
| `/srv/departamentos/proyectos_mixtos` | `root:operaciones` | `3770` (`rwxrws--T`) | **SGID + Sticky Bit** | `g:operaciones:rwx`, `g:finanzas:rwx`, `g:sistemas:rwx`, `g:auditores:r-x` | Colaboración interdepartamental protegida contra borrado accidental por terceros. |

---

## 3. Diseño de Cuotas de Disco por Usuario y Grupo

Las cuotas se habilitaron sobre la partición `/srv/departamentos` mediante `usrquota,grpquota` en `/etc/fstab` con un **periodo de gracia de 7 días** (`604800 s`) para los límites *soft*.

### 3.1 Cuotas por usuario

| Usuario | Rol | Límite Soft (Espacio) | Límite Hard (Espacio) | Límite Soft (Inodos) | Límite Hard (Inodos) |
| :--- | :--- | :---: | :---: | :---: | :---: |
| `clopez` | Analista Financiero | 50 MB (51,200 KiB) | 70 MB (71,680 KiB) | 500 | 700 |
| `amendoza` | Operadora Logística | 50 MB (51,200 KiB) | 70 MB (71,680 KiB) | 500 | 700 |
| `mgarcia` | Gerente de Finanzas | 150 MB (153,600 KiB) | 200 MB (204,800 KiB) | 1,500 | 2,000 |
| `jramirez` | Jefe de Operaciones | 150 MB (153,600 KiB) | 200 MB (204,800 KiB) | 1,500 | 2,000 |
| `aperez` | Admin de Sistemas | 250 MB (256,000 KiB) | 300 MB (307,200 KiB) | 2,500 | 3,000 |
| `rnavarro` | Soporte Técnico | 250 MB (256,000 KiB) | 300 MB (307,200 KiB) | 2,500 | 3,000 |

### 3.2 Cuotas por grupo departamental

| Grupo | Límite Soft (Espacio) | Límite Hard (Espacio) | Límite Soft (Inodos) | Límite Hard (Inodos) |
| :--- | :---: | :---: | :---: | :---: |
| `finanzas` | 300 MB (307,200 KiB) | 400 MB (409,600 KiB) | 3,000 | 4,000 |
| `operaciones` | 300 MB (307,200 KiB) | 400 MB (409,600 KiB) | 3,000 | 4,000 |
| `sistemas` | 500 MB (512,000 KiB) | 600 MB (614,400 KiB) | 5,000 | 6,000 |

---

## 4. Política Formal de Respaldos (RTO / RPO)

### 4.1 Objetivos de recuperación (RTO y RPO)

| Nivel de Criticidad | Activos Cubiertos | RPO (Pérdida Máxima Tolerable) | RTO (Tiempo Máximo de Recuperación) | Frecuencia de Respaldo |
| :--- | :--- | :---: | :---: | :--- |
| **Alta** | `/srv/departamentos/finanzas`, `/etc/sudoers.d`, políticas PAM | **≤ 24 horas** (1 jornada) | **≤ 30 minutos** (archivos individuales) | Full semanal + Incremental diario + Diferencial miércoles |
| **Media** | `/srv/departamentos/operaciones`, `/srv/departamentos/sistemas`, `/srv/departamentos/proyectos_mixtos` | **≤ 24 horas** | **≤ 2 horas** (volumen completo) | Full semanal + Incremental diario |
| **Baja** | `/srv/departamentos/intercambio` | **≤ 7 días** | **≤ 4 horas** | Incluido en ciclo semanal |

### 4.2 Estrategia de tipos de respaldo y retención

| Tipo de Respaldo | Programación (`cron`) | Mecanismo Técnico (`GNU tar`) | Retención | Ventaja Operativa |
| :--- | :--- | :--- | :---: | :--- |
| **Completo (Full)** | Domingos `02:00` | Reinicia `snapshot_base.snar`, respalda el 100% con `--acls --xattrs -p` | **28 días** (4 semanas) | Punto de partida independiente para restauraciones limpias. |
| **Incremental** | Lunes a Sábado `02:00` | Usa `snapshot_incr.snar`, respalda solo cambios desde el día anterior | **14 días** | Ventana de respaldo mínima y bajo consumo de disco. |
| **Diferencial** | Miércoles `14:00` | Copia `snapshot_base.snar` a temporal sin alterarlo; respalda cambios desde el domingo | **14 días** | Acelera la recuperación a mitad de semana (solo Full + 1 Diferencial). |

### 4.3 Controles de integridad y regla 3-2-1
- **Verificación criptográfica:** Cada archivo `.tar.gz` genera un archivo `.sha256` validado automáticamente al finalizar (`sha256sum -c` y `tar -tzf`).
- **Aislamiento de medio:** Los respaldos se escriben en un dispositivo independiente (`/dev/sdc1` montado en `/mnt/respaldos`) y el script soporta sincronización externa por `rsync/SSH` configurando `HABILITAR_REMOTO="true"` en `/etc/novatech/backup.conf`.
- **Auditoría:** Todas las ejecuciones registran fecha, duración, archivos procesados, espacio restante y código de estado en `/var/log/respaldos/backup_YYYYMMDD.log`.

---

## 5. Evidencias y Capturas de Validación

A continuación se documentan las evidencias reales obtenidas en el servidor `sopasserver` (`192.168.1.19`).

### Evidencia 1 — Transferencia, formateo y montaje de volúmenes con `acl,usrquota,grpquota`
**Comandos ejecutados:**
```powershell
scp -r D:\Unidad3\Tarea_3.2 sopas@192.168.1.19:~/
```
```bash
sudo ./configurar_acls_cuotas.sh --formatear --disco-datos /dev/sdb --disco-backup /dev/sdc
cat /etc/fstab
```

![Transferencia de scripts Tarea 3.2 vía SCP](../evidencias/Captura%20de%20pantalla%202026-12-07%20201848.png)

![Formateo ext4, montaje de volúmenes y activación de cuotas de usuario y grupo](../evidencias/Captura%20de%20pantalla%202026-12-07%20202919.png)

![Entradas persistentes en /etc/fstab con opciones acl, usrquota y grpquota](../evidencias/Captura%20de%20pantalla%202026-12-07%20210834.png)

---

### Evidencia 2 — Permisos POSIX avanzados (SGID, Sticky Bit) y herencia de ACLs
**Comandos ejecutados:**
```bash
sudo ./validar_tarea_3_2.sh
ls -ld /srv/departamentos/*
getfacl /srv/departamentos/finanzas /srv/departamentos/proyectos_mixtos
```

*Discos montados (`DATOS_DEPTO` en `/srv/departamentos` y `RESPALDOS_SRV` en `/mnt/respaldos`), archivos `aquota.user` / `aquota.group` y bits especiales (`drwxrws---+`, `drwxrwxrwt`, `drwxrws--T+`):*

![Verificación de discos montados y permisos POSIX con SGID y Sticky Bit](../evidencias/Captura%20de%20pantalla%202026-12-07%20205603.png)

*Listas de Control de Acceso (`getfacl`) en `sistemas`, `finanzas` y `operaciones` (incluyendo ACL específica `user:aperez:rwx` y entradas `default:` heredables):*

![Salida de getfacl en directorios sistemas, finanzas y operaciones](../evidencias/Captura%20de%20pantalla%202026-12-07%20205634.png)

*Verificación de `proyectos_mixtos` con SGID + Sticky Bit (`# flags: -st`) y rechazo de acceso (`Permission denied`) para un usuario ajeno al departamento (`sopas`) sobre `/srv/departamentos/finanzas`:*

![Herencia ACL en finanzas y proyectos_mixtos con protección contra terceros](../evidencias/Captura%20de%20pantalla%202026-12-07%20210933.png)

---

### Evidencia 3 — Verificación de límite de cuotas de disco (`Disk quota exceeded`)
**Comando ejecutado:**
```bash
sudo -u clopez dd if=/dev/zero of=/srv/departamentos/finanzas/test_cuota.bin bs=1M count=80
```
El kernel detiene automáticamente la escritura exactamente al alcanzar el límite **Hard de 70 MiB** (`73400320 bytes`) configurado para `clopez`, devolviendo `Disk quota exceeded`.

![Prueba real de cuota de disco con dd arrojando Disk quota exceeded a los 70 MiB](../evidencias/Captura%20de%20pantalla%202026-12-07%20211100.png)

---

### Evidencia 4 — Programación `cron` y ejecución de respaldos automatizados (Full, Incremental, Diferencial)
**Comandos ejecutados:**
```bash
cat /etc/cron.d/respaldos_novatech
sudo /usr/local/sbin/backup.sh full
echo "Actualizacion contable $(date)" | sudo tee -a /srv/departamentos/finanzas/presupuesto_2026.txt
sudo /usr/local/sbin/backup.sh incremental
sudo /usr/local/sbin/backup.sh diferencial
```

*Ejecución del ciclo completo de respaldos (Full, Incremental y Diferencial) con verificación criptográfica SHA256 y cálculo de espacio restante en `/mnt/respaldos`:*

![Ejecución de backup.sh en modos full, incremental y diferencial](../evidencias/Captura%20de%20pantalla%202026-12-07%20203113.png)

*Programación automática instalada en `/etc/cron.d/respaldos_novatech` y estructura generada en `/mnt/respaldos/novatech` (`snapshot_base.snar`, `snapshot_incr.snar`, paquetes `.tar.gz` y archivos `.sha256`):*

![Crontab configurado y archivos de respaldo con firmas SHA256 en medio secundario](../evidencias/Captura%20de%20pantalla%202026-12-07%20205700.png)

![Archivo /etc/cron.d/respaldos_novatech](../evidencias/Captura%20de%20pantalla%202026-12-07%20211320.png)

*Logs de verificación confirmando integridad `OK` en los 3 tipos de respaldo y ejecución recurrente tras nuevos cambios:*

![Logs de verificación SHA256 OK para respaldos full, incremental y diferencial](../evidencias/Captura%20de%20pantalla%202026-12-07%20205709.png)

![Segunda corrida verificada tras modificación contable Q4](../evidencias/Captura%20de%20pantalla%202026-12-07%20211343.png)

---

### Evidencia 5 — Seguridad de acceso al repositorio de respaldos y procedimiento de restauración
El directorio `/mnt/respaldos/novatech` mantiene permisos estrictos `drwx------` (`700`, propietario `root:root`), bloqueando el acceso a usuarios sin privilegios elevados como se valida en la siguiente captura, y requiriendo ejecución administrativa (`sudo`) para restaurar archivos mediante `restaurar_respaldo.sh`:

![Validación de permisos restringidos sobre archivos financieros y repositorio de respaldos](../evidencias/Captura%20de%20pantalla%202026-12-07%20212010.png)

**Procedimiento de restauración verificada (ejecución como `root` / `sudo`):**
```bash
ARCHIVO_FULL=$(sudo ls -t /mnt/respaldos/novatech/full/*.tar.gz | head -n 1)
sudo ./restaurar_respaldo.sh -a "$ARCHIVO_FULL" -d / -e srv/departamentos/finanzas/presupuesto_2026.txt
sudo cat /srv/departamentos/finanzas/presupuesto_2026.txt
sudo getfacl /srv/departamentos/finanzas/presupuesto_2026.txt
```

---

## 6. Conclusiones

La combinación de bits especiales POSIX (`SGID` y `Sticky Bit`) con Listas de Control de Acceso heredables (`setfacl -d`) permite modelar escenarios empresariales reales sin abrir permisos excesivos a `otros`. Las cuotas de disco por usuario y grupo protegen la estabilidad del volumen compartido evitando que un solo usuario consuma todo el espacio, mientras que la política de respaldos escalonados (Full/Incremental/Diferencial) automatizada en `cron` con preservación de ACLs y verificación `SHA256` garantiza el cumplimiento de los objetivos **RPO (≤ 24 h)** y **RTO (≤ 30 min)**.

---

## 7. Referencias

- Manual pages de Linux: `acl(5)`, `setfacl(1)`, `getfacl(1)`, `quota(1)`, `setquota(8)`, `repquota(8)`, `tar(1)`, `cron(8)`.
- Ubuntu Server 24.04 LTS Documentation — *Backups & Filesystem Quotas*.
