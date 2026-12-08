# Reporte Técnico — Unidad 3 / Tarea 3.3
## Configuración de Almacenamiento Redundante (RAID 5 / NAS) y Servidor de Impresión (CUPS)

---

**Institución:** `[Nombre de tu institución]`  
**Materia:** Administración de Servidores / Sistemas Operativos  
**Unidad:** Unidad 3 — Gestión del Servidor  
**Actividad:** Tarea 3.3 — Configuración de almacenamiento redundante (RAID/NAS) y colas de impresión  
**Alumno:** `[Tu nombre completo]`  
**Matrícula:** `[Tu matrícula]`  
**Docente:** `[Nombre del docente]`  
**Fecha:** `[DD/MM/AAAA]`  
**Repositorio GitHub:** `https://github.com/[tu-usuario]/[tu-repo]/tree/main/Unidad_3/Tarea_3.3`

---

## 1. Introducción y Arquitectura General

Para completar la infraestructura del servidor **NovaTech S.A. de C.V.** sobre **Ubuntu Server 24.04 LTS** (VMware), se implementó un volumen de almacenamiento redundante **RAID 5** por software con `mdadm`, expuesto a la red local como **NAS** mediante **Samba (SMB/CIFS)** y **NFS**, además de un servidor de impresión **CUPS** compartido por **TCP/IP (IPP puerto 631)** con control de prioridades por departamento.

---

## 2. Diagramas de Volumen RAID 5 y Simulación de Fallo

### 2.1 Topología del volumen RAID 5 y servicios NAS

Con 3 discos de 1 GB en RAID 5 (`N = 3`), la capacidad útil es de $(N - 1) \times 1\text{ GB} \approx 2\text{ GB}$, distribuyendo bloques de datos y paridad rotativa entre los 3 miembros, tolerando el fallo completo de **1 disco sin pérdida de información**.

```mermaid
flowchart TD
    subgraph DISCOS["Discos Físicos / Virtuales VMware (1 GB c/u)"]
        D1["/dev/sdd<br/>Bloque A1 | Bloque B1 | Paridad Cp"]
        D2["/dev/sde<br/>Bloque A2 | Paridad Bp | Bloque C1"]
        D3["/dev/sdf<br/>Paridad Ap | Bloque B2 | Bloque C2"]
        D4["/dev/sdg (1 GB)<br/>Disco de Reemplazo (Spare)"]
    end

    MD0["Arreglo Software RAID 5<br/>/dev/md0 (mdadm)<br/>Capacidad util: ~2 GB | Tolerancia: 1 disco"]
    FS["Sistema de Archivos ext4<br/>Montado en /srv/nas_raid5 (UUID en /etc/fstab)"]

    SMB["Samba (SMB/CIFS)<br/>NAS_Compartido | NAS_Finanzas | NAS_Sistemas<br/>Clientes Windows / Linux"]
    NFS["NFSv4 (/etc/exports)<br/>/srv/nas_raid5/compartido y operaciones_nas<br/>Clientes Linux"]

    D1 --> MD0
    D2 --> MD0
    D3 --> MD0
    D4 -.->|"Reconstrucción tras fallo"| MD0
    MD0 --> FS
    FS --> SMB
    FS --> NFS
```

### 2.2 Ciclo de estados ante fallo y reconstrucción de disco

```mermaid
stateDiagram-v2
    [*] --> Sano: mdadm --create (/dev/sdd, sde, sdf)
    Sano: Estado CLEAN [3/3] [UUU]\nLectura/Escritura normal + Paridad completa
    Sano --> Degradado: Fallo inyectado (--fail y --remove /dev/sdf)
    Degradado: Estado DEGRADED [3/2] [UU_]\nServicio activo sin perdida de datos (SHA256 OK)
    Degradado --> Reconstruyendo: Reemplazo insertado (--add /dev/sdg)
    Reconstruyendo: Estado RECOVERY [==>...] \nRecalculando bloques mediante paridad XOR
    Reconstruyendo --> Reconstruido: Sincronizacion 100%
    Reconstruido: Estado CLEAN [3/3] [UUU]\nIntegridad verificada (0% perdida)
```

---

## 3. Configuración del Almacenamiento en Red (Samba y NFS)

### 3.1 Recursos compartidos Samba (`/etc/samba/smb.conf`)

| Recurso SMB | Ruta en RAID 5 | Grupos Autorizados | Permisos | Propósito |
| :--- | :--- | :--- | :--- | :--- |
| `[NAS_Compartido]` | `/srv/nas_raid5/compartido` | `@sistemas`, `@finanzas`, `@operaciones` | Lectura / Escritura (`0664` / `2775`) | Carpeta común redundante de la empresa. |
| `[NAS_Finanzas]` | `/srv/nas_raid5/finanzas_nas` | `@finanzas`, `@auditores` | `@finanzas`: RW · `@auditores`: RO | Documentación financiera protegida con lectura a auditoría. |
| `[NAS_Sistemas]` | `/srv/nas_raid5/sistemas_nas` | `@sistemas` | Lectura / Escritura (`0660` / `2770`) | Repositorio exclusivo de TI y utilidades. |

### 3.2 Exportaciones NFS (`/etc/exports`)

| Directorio Exportado | Subred Permitida | Opciones NFS | Acceso |
| :--- | :--- | :--- | :--- |
| `/srv/nas_raid5/compartido` | `192.168.0.0/16`, `127.0.0.1` | `rw,sync,no_subtree_check` | Lectura / Escritura |
| `/srv/nas_raid5/operaciones_nas` | `192.168.0.0/16`, `127.0.0.1` | `rw,sync,no_subtree_check` | Lectura / Escritura |
| `/srv/nas_raid5/finanzas_nas` | `192.168.0.0/16`, `127.0.0.1` | `ro,sync,no_subtree_check` | Solo Lectura |

---

## 4. Servidor de Impresión CUPS, Controladores y Colas por Prioridad

Se instaló **CUPS** junto con el controlador virtual **`printer-driver-cups-pdf`** (`CUPS-PDF_opt.ppd`), habilitando la interfaz web administrativa (`https://<IP_VM>:631`), la compartición de colas en red local vía **TCP/IP (protocolo IPP puerto 631)** y la administración delegada mediante el grupo `lpadmin` (`aperez`, `rnavarro`).

### 4.1 Tabla de colas de impresión configuradas

| Nombre de Cola | Controlador / Backend | Prioridad Predeterminada | Usuarios Permitidos | Compartida TCP/IP (IPP) | Ubicación |
| :--- | :--- | :---: | :--- | :---: | :--- |
| `Impresora_Finanzas_Alta` | `CUPS-PDF` (`cups-pdf:/`) | **90 (Alta)** | `mgarcia`, `clopez`, `aperez`, `rnavarro`, `root` | Sí (`:631`) | Piso 2 — Finanzas |
| `Impresora_Operaciones_Media` | `CUPS-PDF` (`cups-pdf:/`) | **50 (Media)** | Todos los usuarios | Sí (`:631`) | Planta Baja — Almacén |
| `Impresora_General_Baja` *(Defecto)* | `CUPS-PDF` (`cups-pdf:/`) | **20 (Baja)** | Todos los usuarios | Sí (`:631`) | Área Común — Recepción |

> **Gestión de prioridades:** En CUPS la escala va de `1` (menor) a `100` (mayor). Al pausar temporalmente una cola (`cupsdisable`), enviar un trabajo con `-q 20` y después otro con `-q 95`, el planificador procesa primero el trabajo de prioridad `95` al reanudar (`cupsenable`).

---

## 5. Evidencias y Capturas de Validación

A continuación se muestran las evidencias reales obtenidas en el servidor `sopasserver` (`192.168.1.19`).

### Evidencia 1 — Creación, formateo y estado saludable del arreglo RAID 5 (`/dev/md0`)
**Comandos ejecutados:**
```bash
sudo ./configurar_raid5.sh /dev/sdd /dev/sde /dev/sdf
cat /proc/mdstat
sudo mdadm --detail /dev/md0
findmnt /srv/nas_raid5
```

*Creación del arreglo `/dev/md0` con 3 discos (`/dev/sdd`, `/dev/sde`, `/dev/sdf`), progreso de sincronización inicial (`0.0%` → `38.2%` → `76.4%`) y estado sano `[3/3] [UUU]`:*

![Creación y sincronización inicial del arreglo RAID 5 /dev/md0](../evidencias/Captura%20de%20pantalla%202026-12-07%20222520.png)

*Formateo en `ext4`, persistencia en `/etc/mdadm/mdadm.conf`, actualización de `initramfs` y montaje en `/srv/nas_raid5`:*

![Formateo ext4 y montaje persistente de /dev/md0 en /srv/nas_raid5](../evidencias/Captura%20de%20pantalla%202026-12-07%20222538.png)

*Detalle inicial `mdadm --detail /dev/md0` en estado `clean` (`2044.00 MiB`, 3 discos activos) y registro de hash SHA256 previo al fallo (`eb33f9f5...`):*

![Estado inicial sano del RAID 5 y hash SHA256 previo al fallo](../evidencias/Captura%20de%20pantalla%202026-12-07%20222612.png)

---

### Evidencia 2 — Simulación de fallo de disco (`/dev/sdf`), modo degradado y reconstrucción con `/dev/sdg`
**Comando ejecutado:**
```bash
sudo ./simular_fallo_raid.sh /dev/sdf /dev/sdg
```
Se observa la inyección de fallo (`mdadm: set /dev/sdf faulty`), remoción en caliente (`hot removed`), continuidad operativa en modo **`clean, degraded [3/2] [UU_]`** (lectura SHA256 coincidente y escritura exitosa de `escrito_en_degradado.txt`), inserción del disco de reemplazo `/dev/sdg`, progreso de reconstrucción (`recovery 0.0%` → `38.4%` → `76.4%`) y retorno al estado sano **`[3/3] [UUU]`**:

![Simulación completa de fallo, modo degradado y reconstrucción RAID 5 con /dev/sdg](../evidencias/Captura%20de%20pantalla%202026-12-07%20222625.png)

*Validación final del volumen reconstruido mostrando `/dev/sdd`, `/dev/sde` y `/dev/sdg` en estado `active sync` (`State: clean`) y montaje activo en `/srv/nas_raid5`:*

![Reporte de validación del RAID 5 reconstruido con /dev/sdg](../evidencias/Captura%20de%20pantalla%202026-12-07%20222655.png)

![Comprobación directa de /proc/mdstat, mdadm --detail y findmnt /srv/nas_raid5](../evidencias/Captura%20de%20pantalla%202026-12-07%20222824.png)

---

### Evidencia 3 — Compartición NAS de red por Samba (`smb.conf`) y NFS (`exports`)
**Comandos ejecutados:**
```bash
sudo ./configurar_nas_red.sh
sudo testparm -s
showmount -e localhost
findmnt /mnt/prueba_nfs
```

*Validación de `smb.conf`, habilitación de usuarios Samba departamentales, activación de `smbd`/`nmbd`, exportación NFS y prueba exitosa de montaje local en `/mnt/prueba_nfs`:*

![Configuración de Samba, usuarios SMB, NFS y prueba de montaje /mnt/prueba_nfs](../evidencias/Captura%20de%20pantalla%202026-12-07%20222556.png)

*Reporte de validación de recursos Samba, listado `pdbedit -L`, exportaciones `exportfs -v`, `showmount -e` y montaje `nfs4`:*

![Validación de servicios Samba y NFS sobre /srv/nas_raid5](../evidencias/Captura%20de%20pantalla%202026-12-07%20222714.png)

*Salida detallada de `sudo testparm -s` confirmando `[global]`, `[NAS_Compartido]`, `[NAS_Finanzas]` y `[NAS_Sistemas]`:*

![Validación completa de smb.conf mediante testparm -s](../evidencias/Captura%20de%20pantalla%202026-12-07%20222920.png)

---

### Evidencia 4 — Servidor de impresión CUPS, controladores, colas y demostración de prioridades (CLI)
**Comandos ejecutados:**
```bash
sudo ./configurar_cups.sh
ss -tlnp | grep ':631'
lpstat -t
lpoptions -p Impresora_Finanzas_Alta
lpoptions -p Impresora_General_Baja
```

*Instalación de CUPS y `printer-driver-cups-pdf`, detección de `CUPS-PDF_opt.ppd`, creación de las 3 colas compartidas por IPP/TCP-IP y demostración de prioridad (`1st root 4 Cierre_Urgente_P95` adelantando a `2nd root 3 Reporte_Rutinario_P20`), junto con los PDFs generados en `/root/PDF/`:*

![Configuración de CUPS, prueba de prioridad P95 sobre P20 y generación de PDFs](../evidencias/Captura%20de%20pantalla%202026-12-07%20222644.png)

*Verificación del puerto TCP/IP `:631` en estado `LISTEN`, estado de colas (`lpstat -t`), atributos `job-priority=90 / 50 / 20`, `printer-is-shared=true` e historial de trabajos completados:*

![Validación de puerto 631, colas CUPS, prioridades y trabajos completados](../evidencias/Captura%20de%20pantalla%202026-12-07%20222737.png)

![Comprobación directa ss -tlnp, lpstat -t y lpoptions](../evidencias/Captura%20de%20pantalla%202026-12-07%20222946.png)

---

### Evidencia 5 — Interfaz Web de CUPS (GUI) — Impresoras compartidas y trabajos completados
Acceso por navegador web al servidor CUPS (`https://192.168.1.19:631`) mostrando las colas configuradas con sus descripciones, ubicaciones y controlador `Generic CUPS-PDF Printer (w/ options)`, así como el historial de trabajos procesados:

![Interfaz Web OpenPrinting CUPS — Lista de Impresoras configuradas](../evidencias/Captura%20de%20pantalla%202026-12-07%20223130.png)

![Interfaz Web OpenPrinting CUPS — Historial de Trabajos completados](../evidencias/Captura%20de%20pantalla%202026-12-07%20223203.png)

---

## 6. Conclusiones

La implementación de un arreglo **RAID 5** mediante `mdadm` garantiza continuidad operativa y tolerancia ante fallos físicos de disco sin interrumpir el acceso de los usuarios al NAS. Al combinar **Samba** y **NFS** sobre el mismo volumen redundante se ofrece interoperabilidad directa tanto para estaciones Windows como Linux, respetando el esquema de grupos departamentales. Finalmente, **CUPS** centraliza la gestión de impresión con controladores virtuales verificables, compartición estándar sobre TCP/IP (IPP puerto 631) y políticas de prioridad por departamento que aseguran atención inmediata a trabajos críticos.

---

## 7. Referencias

- Manual pages de Linux: `mdadm(8)`, `md(4)`, `smb.conf(5)`, `exports(5)`, `cupsd.conf(5)`, `lpadmin(8)`, `lp(1)`, `lpstat(1)`.
- Ubuntu Server 24.04 LTS Documentation — *Software RAID (mdadm), Samba File Server, NFS & CUPS Print Server*.
