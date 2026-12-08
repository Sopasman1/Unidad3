# Unidad 3 — Tarea 3.2: Permisos Avanzados, Cuotas de Disco y Política de Respaldos Automatizados

Implementación completa sobre **Ubuntu Server 24.04 LTS** (VMware) dando continuidad al esquema organizativo de **NovaTech S.A. de C.V.** creado en la Tarea 3.1.

---

## Estructura de archivos

| Archivo | Descripción |
| :--- | :--- |
| `configurar_acls_cuotas.sh` | Formatea y monta volúmenes ext4 (`/srv/departamentos` y `/mnt/respaldos`), aplica permisos POSIX (SGID/Sticky Bit), ACLs con herencia y cuotas por usuario/grupo. |
| `backup.sh` | Script automatizado de respaldos comprimidos (`full`, `incremental`, `diferencial`) con preservación de ACLs, montaje de medio secundario, verificación SHA256, rotación por retención y soporte opcional `rsync/SSH`. |
| `restaurar_respaldo.sh` | Restaura respaldos completos o archivos individuales validando primero su checksum SHA256 y preservando permisos POSIX/ACLs. |
| `backup.conf` | Plantilla de configuración del motor de respaldos (ubicada en `/etc/novatech/backup.conf`). |
| `fstab.template` | Plantilla comentada de `/etc/fstab` con opciones `acl,usrquota,grpquota`. |
| `crontab_respaldos.example` | Programación `cron` de ejemplo para instalar en `/etc/cron.d/respaldos_novatech`. |
| `validar_tarea_3_2.sh` | Script de auditoría integral que genera `evidencia_validacion_3_2.txt`. |
| `Reporte_Tecnico_Tarea_3_2.md` | Plantilla del Reporte Técnico con diseño RTO/RPO, tablas de ACLs/cuotas y guía de capturas para exportar a PDF. |

---

## Preparación previa en VMware

Antes de iniciar la VM (apagada), agrega **2 discos virtuales SCSI/SATA nuevos**:
- **Disco 2 (`2 GB`):** Aparecerá normalmente como `/dev/sdb` → se montará en `/srv/departamentos` con `acl,usrquota,grpquota`.
- **Disco 3 (`2 GB`):** Aparecerá normalmente como `/dev/sdc` → se montará en `/mnt/respaldos` (medio secundario).

Verifica los nombres asignados dentro de Ubuntu con:
```bash
lsblk
```

---

## Guía rápida de ejecución

```bash
cd ~/Tarea_3.2
sed -i 's/\r$//' *.sh *.conf *.example *.template
chmod +x *.sh

# 1. Preparar discos, permisos POSIX/ACLs y cuotas de disco
sudo ./configurar_acls_cuotas.sh --formatear --disco-datos /dev/sdb --disco-backup /dev/sdc

# 2. Instalar backup.sh, configuración y programación cron en rutas del sistema
sudo mkdir -p /etc/novatech /var/log/respaldos
sudo cp backup.conf /etc/novatech/backup.conf
sudo install -m 0750 -o root -g root backup.sh /usr/local/sbin/backup.sh
sudo install -m 0644 -o root -g root crontab_respaldos.example /etc/cron.d/respaldos_novatech

# 3. Ejecutar pruebas de respaldo (Full -> cambio de archivo -> Incremental -> Diferencial)
sudo /usr/local/sbin/backup.sh full
echo "Actualizacion contable $(date)" | sudo tee -a /srv/departamentos/finanzas/presupuesto_2026.txt
sudo /usr/local/sbin/backup.sh incremental
sudo /usr/local/sbin/backup.sh diferencial

# 4. Generar reporte de validación
sudo ./validar_tarea_3_2.sh
```

---

## Pruebas clave para evidencias del PDF

1. **Verificación de herencia SGID + ACLs:**
   ```bash
   sudo -u clopez touch /srv/departamentos/finanzas/archivo_herencia.txt
   ls -l /srv/departamentos/finanzas/archivo_herencia.txt
   getfacl /srv/departamentos/finanzas/archivo_herencia.txt
   ```
2. **Verificación de Sticky Bit (`/srv/departamentos/intercambio`):**
   ```bash
   sudo -u clopez sh -c 'echo "Documento de Carlos" > /srv/departamentos/intercambio/nota_clopez.txt'
   sudo -u amendoza rm /srv/departamentos/intercambio/nota_clopez.txt   # Debe fallar: Operation not permitted
   ```
3. **Verificación de límite de cuotas (Soft 50 MB / Hard 70 MB para `clopez`):**
   ```bash
   sudo -u clopez dd if=/dev/zero of=/srv/departamentos/finanzas/test_cuota.bin bs=1M count=80
   sudo repquota -ug /srv/departamentos
   # Limpiar después de capturar la evidencia:
   sudo rm -f /srv/departamentos/finanzas/test_cuota.bin
   ```
4. **Simulación de pérdida y restauración exitosa:**
   ```bash
   sudo sha256sum /srv/departamentos/finanzas/presupuesto_2026.txt
   sudo rm -f /srv/departamentos/finanzas/presupuesto_2026.txt
   sudo ls -l /srv/departamentos/finanzas/presupuesto_2026.txt   # Confirmar borrado

   ARCHIVO_FULL=$(sudo ls -t /mnt/respaldos/novatech/full/*.tar.gz | head -n 1)
   sudo ./restaurar_respaldo.sh -a "$ARCHIVO_FULL" -d / -e srv/departamentos/finanzas/presupuesto_2026.txt

   sudo cat /srv/departamentos/finanzas/presupuesto_2026.txt
   sudo getfacl /srv/departamentos/finanzas/presupuesto_2026.txt
   ```
