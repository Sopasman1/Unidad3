# Manual Técnico — Unidad 3 / Tarea 3.1
## Automatización de Administración de Usuarios, Grupos y Políticas de Acceso

---

**Institución:** `[Nombre de tu institución]`  
**Materia:** Administración de Servidores / Sistemas Operativos  
**Unidad:** Unidad 3 — Gestión del Servidor  
**Actividad:** Tarea 3.1 — Automatización de administración de usuarios, grupos y políticas de acceso  
**Alumno:** `[Tu nombre completo]`  
**Matrícula:** `[Tu matrícula]`  
**Docente:** `[Nombre del docente]`  
**Fecha:** `[DD/MM/AAAA]`  
**Repositorio GitHub:** `https://github.com/[tu-usuario]/[tu-repo]/tree/main/Unidad_3/Tarea_3.1`

---

## 1. Introducción y Objetivo

El presente manual documenta el diseño e implementación de una solución automatizada en **Ubuntu Server 24.04 LTS** para administrar identidades, roles departamentales y directivas de seguridad de acceso bajo el **principio de mínimo privilegio**.

### 1.1 Entorno de laboratorio

| Componente | Especificación |
| :--- | :--- |
| Hipervisor | VMware Workstation |
| Sistema Operativo | Ubuntu Server 24.04.5 LTS (64-bit, kernel 6.8.0-155-generic) |
| Hostname / IP | `sopasserver` (`192.168.1.19`) |
| Administración CLI | Bash + OpenSSH Server |
| Administración GUI | Cockpit Web Console (`https://192.168.1.19:9090`) |
| Módulos de Seguridad | `sudo` (`/etc/sudoers.d`), `pam_faillock`, `pam_time` |

---

## 2. Esquema Organizativo y Diagramación de Grupos

Se diseñó la estructura de identidades para la empresa ficticia **NovaTech S.A. de C.V.**, separando **grupos primarios (departamentales)** y **grupos secundarios (roles transversales)** con identificadores GID estandarizados para mantener consistencia con las tareas posteriores de almacenamiento (ACLs, cuotas, RAID y colas de impresión).

### 2.1 Diagrama de departamentos, grupos y usuarios

```mermaid
flowchart TD
    ORG["NovaTech S.A. de C.V.<br/>Servidor Ubuntu 24.04 LTS"]

    ORG --> G_SIS["Departamento: sistemas<br/>(GID 2001)"]
    ORG --> G_FIN["Departamento: finanzas<br/>(GID 2002)"]
    ORG --> G_OPE["Departamento: operaciones<br/>(GID 2003)"]

    G_SIS --> U1["aperez<br/>Ana Pérez (Admin Sistemas)"]
    G_SIS --> U2["rnavarro<br/>Roberto Navarro (Soporte)"]

    G_FIN --> U3["mgarcia<br/>María García (Gerente)"]
    G_FIN --> U4["clopez<br/>Carlos López (Analista)"]
    G_FIN --> U7["bcastillo<br/>Bruno Castillo (Becario Temporal)"]

    G_OPE --> U5["jramirez<br/>Jorge Ramírez (Jefe Oper.)"]
    G_OPE --> U6["amendoza<br/>Andrea Mendoza (Operadora)"]

    R_SOP["Rol Secundario: soporte_remoto<br/>(GID 2011)"]
    R_RES["Rol Secundario: respaldos<br/>(GID 2012)"]
    R_AUD["Rol Secundario: auditores<br/>(GID 2010)"]

    U1 -.-> R_SOP
    U1 -.-> R_RES
    U2 -.-> R_SOP
    U3 -.-> R_AUD
    U5 -.-> R_RES
    U7 -.-> R_AUD
```

---

## 3. Tabla de Permisos por Rol y Políticas de Acceso

### 3.1 Matriz de grupos y privilegios

| Grupo / Rol | Tipo | GID | Privilegios `sudo` | Horario de Acceso (`pam_time`) | Política de Bloqueo (`pam_faillock`) |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `sistemas` | Primario | 2001 | Gestión de servicios (`systemctl`, `journalctl`), paquetes (`apt`), usuarios y `faillock` | 24/7 (`Al0000-2400`) | 3 intentos / 10 min bloqueo |
| `finanzas` | Primario | 2002 | Ninguno | Lunes a Viernes 08:00–18:00 (`Wk0800-1800`) | 3 intentos / 10 min bloqueo |
| `operaciones` | Primario | 2003 | Ninguno | Lunes a Sábado 06:00–22:00 (`MoTuWeThFrSa0600-2200`) | 3 intentos / 10 min bloqueo |
| `auditores` | Secundario | 2010 | Ninguno (solo lectura en datos vía ACLs en Tarea 3.2) | Hereda horario de usuario | 3 intentos / 10 min bloqueo |
| `soporte_remoto` | Secundario | 2011 | Reinicio de `cups`/`smbd` y gestión de impresoras (`lpadmin`, `cupsenable`, `cupsdisable`) | Hereda horario de usuario | 3 intentos / 10 min bloqueo |
| `respaldos` | Secundario | 2012 | Ejecución controlada de `/usr/local/sbin/backup.sh`, `tar` y `rsync` | Hereda horario de usuario | 3 intentos / 10 min bloqueo |

### 3.2 Catálogo de cuentas provisionadas (`usuarios.csv`)

| Usuario | Nombre Completo | Grupo Primario | Grupos Secundarios | Home y Permisos | Expiración de Cuenta | Horario Permitido |
| :--- | :--- | :--- | :--- | :--- | :---: | :--- |
| `aperez` | Ana Pérez | `sistemas` | `soporte_remoto, respaldos` | `/home/aperez` (`750`) | `2027-12-31` | 24/7 |
| `rnavarro` | Roberto Navarro | `sistemas` | `soporte_remoto` | `/home/rnavarro` (`750`) | `2027-12-31` | 24/7 |
| `mgarcia` | María García | `finanzas` | `auditores` | `/home/mgarcia` (`750`) | `2027-12-31` | L–V 08:00–18:00 |
| `clopez` | Carlos López | `finanzas` | — | `/home/clopez` (`750`) | `2027-12-31` | L–V 08:00–18:00 |
| `jramirez` | Jorge Ramírez | `operaciones` | `respaldos` | `/home/jramirez` (`750`) | `2027-12-31` | L–S 06:00–22:00 |
| `amendoza` | Andrea Mendoza | `operaciones` | — | `/home/amendoza` (`750`) | `2027-12-31` | L–S 06:00–22:00 |
| `bcastillo` | Bruno Castillo | `finanzas` | `auditores` | `/home/bcastillo` (`750`) | `2027-03-31` | L–V 09:00–14:00 |

> **Política de contraseñas aplicada a todas las cuentas:** Cambio obligado en el primer inicio de sesión (`chage -d 0`), vigencia máxima de 90 días (`-M 90`), mínimo de 7 días entre cambios (`-m 7`) y aviso 14 días antes de caducar (`-W 14`).

---

## 4. Código Documentado de Automatización

### 4.1 Archivo de entrada (`usuarios.csv`)

```csv
usuario,nombre_completo,grupo_primario,grupos_secundarios,password_temporal,fecha_expiracion,horario_clave
aperez,Ana Perez,sistemas,"soporte_remoto,respaldos",TempSist#2026,2027-12-31,sistemas
rnavarro,Roberto Navarro,sistemas,soporte_remoto,TempSist#2026,2027-12-31,sistemas
mgarcia,Maria Garcia,finanzas,auditores,TempFin#2026,2027-12-31,finanzas
clopez,Carlos Lopez,finanzas,,TempFin#2026,2027-12-31,finanzas
jramirez,Jorge Ramirez,operaciones,respaldos,TempOper#2026,2027-12-31,operaciones
amendoza,Andrea Mendoza,operaciones,,TempOper#2026,2027-12-31,operaciones
bcastillo,Bruno Castillo,finanzas,auditores,TempBeca#2026,2027-03-31,becarios
```

### 4.2 Script de altas automatizadas (`alta_usuarios.sh`)

Funciones principales implementadas:
- Validación de ejecución como `root` y existencia del CSV.
- Creación idempotente de los 6 grupos con GIDs fijos (`groupadd -g`).
- Provisionamiento con `useradd --create-home --shell /bin/bash`, permisos `750` en `/home/<usuario>`, carga de contraseña temporal con `chpasswd`, cambio forzado con `chage -d 0`, expiración con `chage -E` y asignación de grupos secundarios con `usermod -aG`.
- Registro completo de eventos en `/var/log/gestion_usuarios.log`.

*(Incluir aquí el código fuente completo de `alta_usuarios.sh` o referenciar su archivo adjunto en el repositorio `Unidad_3/Tarea_3.1/alta_usuarios.sh`.)*

### 4.3 Script de bajas seguras (`baja_usuarios.sh`)

Funciones principales implementadas:
- Protección contra eliminación accidental de cuentas del sistema (`UID < 1000`, `root` o sesión `sudo` activa).
- Bloqueo y expiración inmediata (`usermod -L -e 1`), cierre de procesos activos (`pkill`), respaldo comprimido `.tar.gz` del directorio `/home/<usuario>` en `/var/backups/usuarios_baja/` y eliminación con `userdel -r`.
- Soporte de modo simulación (`--dry-run`), baja individual (`-u`) y baja masiva desde CSV (`-f`).

---

## 5. Políticas de Seguridad Implementadas (`aplicar_politicas.sh`)

Antes de aplicar modificaciones, el script crea un respaldo automático en `/var/backups/politicas_seguridad_<timestamp>/`.

### 5.1 Control granular de `sudoers`
- Archivo `00-auditoria-sudo`: activa `use_pty`, auditoría en `/var/log/sudo.log`, máximo 3 intentos de contraseña y caducidad de caché de 5 minutos.
- Archivos `10-sistemas`, `20-soporte-remoto` y `30-respaldos`: utilizan `Cmnd_Alias` para restringir comandos específicos por grupo.
- Cada archivo se valida sintácticamente con `visudo -cf` antes de instalarse con permisos `0440`.

### 5.2 Bloqueo por intentos fallidos (`pam_faillock`)
- Configuración en `/etc/security/faillock.conf`:
  - `deny = 3`: bloquea la cuenta al tercer intento fallido.
  - `fail_interval = 900`: ventana de conteo de 15 minutos.
  - `unlock_time = 600`: desbloqueo automático tras 10 minutos.
  - `audit`: registra en el log de autenticación los intentos fallidos.
- Integración limpia en Ubuntu 24.04 mediante perfiles de `pam-auth-update` (`faillock_notify` con prioridad `1024` y `faillock` con prioridad `0`), actualizando `/etc/pam.d/common-auth` y `/etc/pam.d/common-account`.

### 5.3 Horarios de acceso (`pam_time`)
- Reglas generadas automáticamente por usuario en `/etc/security/time.conf` a partir del catálogo CSV, dado que `pam_time` evalúa identidades de usuario.
- Habilitación de `account required pam_time.so` en `/etc/pam.d/sshd` y `/etc/pam.d/login` para controlar sesiones interactivas sin afectar tareas programadas (`cron`).

---

## 6. Pruebas y Capturas de Validación

A continuación se presentan las evidencias reales ejecutadas sobre el servidor `sopasserver` (`192.168.1.19`) validando tanto por línea de comandos (CLI) como por interfaz gráfica (Cockpit).

### Evidencia 1 — Transferencia de scripts y ejecución de `alta_usuarios.sh` y `aplicar_politicas.sh`
**Comandos ejecutados:**
```powershell
scp -r D:\Unidad3\Tarea_3.1 sopas@192.168.1.19:~/
```
```bash
cd ~/Tarea_3.1 && chmod +x *.sh
sudo ./alta_usuarios.sh
sudo ./aplicar_politicas.sh
```

![Transferencia de scripts Tarea 3.1 vía SCP](../evidencias/Captura%20de%20pantalla%202026-12-07%20195304.png)

![Ejecución de alta_usuarios.sh y aplicar_politicas.sh](../evidencias/Captura%20de%20pantalla%202026-12-07%20195718.png)

*Comprobación de idempotencia en segunda ejecución de `alta_usuarios.sh` (`0 usuarios creados, 7 actualizados` sin duplicación de grupos ni cuentas):*

![Ejecución idempotente de alta_usuarios.sh](../evidencias/Captura%20de%20pantalla%202026-12-07%20223331.png)

---

### Evidencia 2 — Grupos, permisos de directorios `/home`, grupos secundarios y políticas `chage`
**Comando ejecutado:**
```bash
sudo ./validar_tarea_3_1.sh
```

*Grupos departamentales y transversales creados con sus GIDs definidos:*

![Validación de grupos departamentales y roles](../evidencias/Captura%20de%20pantalla%202026-12-07%20195735.png)

*Cuentas de usuario, membresía a grupos secundarios y permisos restrictivos `drwxr-x---` (`750`) en `/home/*`:*

![Validación de usuarios, grupos secundarios y directorios home](../evidencias/Captura%20de%20pantalla%202026-12-07%20195743.png)

*Políticas de cambio forzado (`password must be changed`), caducidad (`7 / 90 / 14` días) y fechas de expiración (`2027-12-31` y `2027-03-31` para cuenta temporal `bcastillo`):*

![Políticas de contraseña y expiración chage -l](../evidencias/Captura%20de%20pantalla%202026-12-07%20195754.png)

---

### Evidencia 3 — Cambio forzado de contraseña temporal en el primer inicio de sesión
**Comando ejecutado desde Windows:**
```powershell
ssh mgarcia@192.168.1.19
```
Se valida que el servidor exige obligatoriamente cambiar la contraseña temporal (`You are required to change your password immediately (administrator enforced)`) y confirma el cambio (`passwd: password updated successfully`).

![Cambio forzado de contraseña temporal de mgarcia por SSH](../evidencias/Captura%20de%20pantalla%202026-12-07%20223647.png)

---

### Evidencia 4 — Control granular de `sudoers` por rol
**Comandos ejecutados:**
```bash
sudo -l -U aperez
sudo -l -U rnavarro
sudo -l -U mgarcia
sudo -l -U jramirez
```
Se comprueba que `aperez` y `rnavarro` disponen únicamente de los comandos delegados a `sistemas` y `soporte_remoto`, `jramirez` solo tiene permisos del rol `respaldos`, y `mgarcia` (Finanzas) no tiene acceso a `sudo` (`User mgarcia is not allowed to run sudo on sopasserver`).

![Control granular de sudoers en reporte de validación](../evidencias/Captura%20de%20pantalla%202026-12-07%20195806.png)

![Verificación directa sudo -l -U aperez, rnavarro y mgarcia](../evidencias/Captura%20de%20pantalla%202026-12-07%20223742.png)

---

### Evidencia 5 — Política de bloqueo por intentos fallidos (`pam_faillock`)
**Configuración aplicada e integración PAM (`common-auth`, `common-account`):**

![Configuración activa de pam_faillock y pam_time](../evidencias/Captura%20de%20pantalla%202026-12-07%20195819.png)

**Prueba real de bloqueo tras 3 intentos fallidos por SSH con `clopez`:**
```bash
sudo faillock --user clopez
sudo tail -n 15 /var/log/auth.log
```
Se observan los 3 registros fallidos (`Valid: V`) desde `192.168.1.18` y el mensaje del sistema en `/var/log/auth.log`: `pam_faillock(sshd:auth): Consecutive login failures for user clopez account temporarily locked`.

![Prueba de bloqueo de cuenta clopez con faillock y auth.log](../evidencias/Captura%20de%20pantalla%202026-12-07%20223953.png)

---

### Evidencia 6 — Restricción de horarios de acceso (`pam_time`)
**Comando ejecutado:**
```bash
sed -n '/INICIO POLITICA HORARIOS/,/FIN POLITICA HORARIOS/p' /etc/security/time.conf
```

![Reglas activas de horarios de acceso en /etc/security/time.conf](../evidencias/Captura%20de%20pantalla%202026-12-07%20224049.png)

---

### Evidencia 7 — Validación desde Interfaz Gráfica (Cockpit)
Acceso al panel web administrativo **Cockpit** (`https://192.168.1.19:9090` → **Cuentas**) verificando visualmente las 7 cuentas departamentales, sus UIDs (`1001`–`1007`), el inicio de sesión reciente de `mgarcia` y la pertenencia a todos los grupos primarios y secundarios configurados.

![Administración y verificación visual de cuentas y grupos en Cockpit](../evidencias/Captura%20de%20pantalla%202026-12-07%20224520.png)

> **Nota sobre bajas automatizadas:** El script `baja_usuarios.sh` se encuentra documentado e incluido en el repositorio (`Unidad_3/Tarea_3.1/baja_usuarios.sh`) con soporte de bloqueo inmediato, cierre de procesos, respaldo `.tar.gz` del `/home` y eliminación segura; las cuentas se conservaron activas en el servidor para dar continuidad a las Tareas 3.2 y 3.3.

---

## 7. Conclusiones

La automatización mediante scripts en Bash integrados con un catálogo CSV reduce drásticamente errores humanos al dar de alta y baja cuentas, garantiza la estandarización de GIDs, permisos `750` en directorios personales y caducidad de contraseñas. Complementar la gestión con `sudoers` granular validado por `visudo`, `pam_faillock` y `pam_time` fortalece la superficie de ataque del servidor frente a escalación de privilegios, ataques de fuerza bruta y accesos fuera de jornada laboral.

---

## 8. Referencias

- Ubuntu Server Documentation — *User Management & PAM Security* (Ubuntu 24.04 LTS).
- Manual pages de Linux: `useradd(8)`, `usermod(8)`, `chage(1)`, `sudoers(5)`, `visudo(8)`, `pam_faillock(8)`, `pam_time(8)`, `time.conf(5)`.
- CIS Ubuntu Linux 24.04 LTS Benchmark — *Configure PAM & Sudo*.
