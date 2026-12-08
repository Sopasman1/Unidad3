# Unidad 3 — Tarea 3.3: Almacenamiento Redundante (RAID 5 / NAS) y Servidor de Impresión (CUPS)

Implementación completa sobre **Ubuntu Server 24.04 LTS** (VMware) con arreglo **RAID 5** por software (`mdadm`), compartición de red **Samba (SMB/CIFS)** y **NFS**, simulación documentada de fallo/reconstrucción de disco y servidor de impresión **CUPS** compartido mediante TCP/IP (IPP puerto 631).

---

## Estructura de archivos

| Archivo | Descripción |
| :--- | :--- |
| `configurar_raid5.sh` | Crea el arreglo RAID 5 (`/dev/md0`) con 3 discos, formatea en `ext4`, persiste en `/etc/mdadm/mdadm.conf` y `/etc/fstab`, y monta `/srv/nas_raid5`. |
| `simular_fallo_raid.sh` | Simula fallo (`--fail`), remoción (`--remove`), verifica continuidad en modo degradado, reconstruye con un 4to disco (`--add`), valida SHA256 y genera `logs_degradacion_reconstruccion.log`. |
| `configurar_nas_red.sh` | Instala y configura **Samba** y **NFS** sobre `/srv/nas_raid5`, registra usuarios Samba de NovaTech y prueba el montaje NFS local. |
| `configurar_cups.sh` | Instala **CUPS** + `printer-driver-cups-pdf`, habilita compartición TCP/IP (`:631`), crea 3 colas con prioridades diferenciadas y prueba el ordenamiento por prioridad. |
| `smb.conf` | Configuración de recursos compartidos Samba (`/etc/samba/smb.conf`). |
| `exports` | Exportaciones de red NFS (`/etc/exports`). |
| `cupsd.conf.template` | Configuración de CUPS con administración web y compartición LAN TCP/IP. |
| `validar_tarea_3_3.sh` | Genera el reporte integral `evidencia_validacion_3_3.txt`. |
| `Reporte_Tecnico_Tarea_3_3.md` | Plantilla completa del Reporte Técnico con diagramas RAID 5, tablas NAS/CUPS y guía de capturas para exportar a PDF. |

---

## Preparación previa en VMware

Con la VM apagada, en **VM Settings → Add → Hard Disk** agrega **4 discos virtuales SCSI de 1 GB** cada uno:
- **Discos 4, 5 y 6 (`/dev/sdd`, `/dev/sde`, `/dev/sdf`):** Integran el arreglo **RAID 5** (`/dev/md0`, capacidad útil ≈ 2 GB).
- **Disco 7 (`/dev/sdg`):** Disco libre de reemplazo para la simulación de fallo y reconstrucción.

*(Si en tu VM usaste otros nombres de dispositivo, confírmalos con `lsblk` antes de ejecutar los scripts.)*

---

## Guía rápida de ejecución

```bash
cd ~/Tarea_3.3
sed -i 's/\r$//' *.sh smb.conf exports cupsd.conf.template
chmod +x *.sh

# 1. Crear y montar RAID 5 (/dev/md0 -> /srv/nas_raid5)
sudo ./configurar_raid5.sh /dev/sdd /dev/sde /dev/sdf

# 2. Configurar Samba y NFS sobre el volumen RAID 5
sudo ./configurar_nas_red.sh

# 3. Simular fallo de /dev/sdf y reconstrucción con /dev/sdg
#    (genera logs_degradacion_reconstruccion.log para subir a GitHub)
sudo ./simular_fallo_raid.sh /dev/sdf /dev/sdg

# 4. Instalar y configurar servidor de impresión CUPS + 3 colas con prioridades
sudo ./configurar_cups.sh

# 5. Generar reporte completo de validación
sudo ./validar_tarea_3_3.sh
```

> **Importante para GitHub:** Al terminar la simulación de fallo/reconstrucción, copia el archivo generado `logs_degradacion_reconstruccion.log` de tu VM de vuelta a esta carpeta (`scp <usuario>@<IP_VM>:~/Tarea_3.3/logs_degradacion_reconstruccion.log D:\Unidad3\Tarea_3.3\`) para subirlo al repositorio junto con los scripts y archivos de configuración.

---

## Pruebas rápidas desde Windows (evidencia visual excelente)

1. **Unidad compartida Samba (NAS):**
   En el Explorador de Archivos de Windows (o `Win + R`) escribe:
   ```text
   \\<IP_VM>\NAS_Compartido
   ```
   Inicia sesión con `aperez` o `mgarcia` y contraseña `NovaNas#2026`. Crea un archivo de texto y verifica que aparece en `/srv/nas_raid5/compartido` dentro de Ubuntu.
2. **Interfaz Web de CUPS:**
   Abre `https://<IP_VM>:631` en tu navegador → pestañas **Printers** y **Jobs** (para autenticarte en *Administration*, usa `aperez` o tu usuario admin de la VM).
3. **Agregar impresora compartida TCP/IP (IPP) en Windows:**
   *Configuración → Bluetooth y dispositivos → Impresoras y escáneres → Agregar dispositivo → Agregar manualmente → Seleccionar una impresora compartida por nombre* y pega:
   ```text
   http://<IP_VM>:631/printers/Impresora_General_Baja
   ```
   Elige controlador **Generic / MS Publisher Imagesetter** (o **Microsoft Print to PDF / Generic PostScript**) y envía una página de prueba.
4. **Vista gráfica de RAID 5 en Cockpit:**
   Abre `https://<IP_VM>:9090` → **Storage** para visualizar el dispositivo RAID `/dev/md0` y sus 3 discos miembros.
