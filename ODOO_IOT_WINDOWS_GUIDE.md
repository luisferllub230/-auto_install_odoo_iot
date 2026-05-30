# Odoo IoT Box en Windows — Guía de Instalación y Configuración

Guía completa para instalar el IoT Box de Odoo 17.0 en Windows y conectarlo
a una instancia en Odoo.sh. El instalador descarga el **instalador oficial de Odoo**
desde `nightly.odoo.com` y lo configura automáticamente en modo IoT.

> **Para usuarios no técnicos:** vaya directamente a [3. Usar el instalador (.exe)](#3-usar-el-instalador-exe).
> No necesita saber programación ni PowerShell.

---

## Tabla de contenido

1. [Arquitectura del sistema](#1-arquitectura-del-sistema)
2. [Requisitos previos](#2-requisitos-previos)
3. [Usar el instalador (.exe)](#3-usar-el-instalador-exe)
4. [Uso avanzado — PowerShell directo](#4-uso-avanzado--powershell-directo)
5. [Configuración mediante config.json](#5-configuración-mediante-configjson)
6. [Verificar la instalación](#6-verificar-la-instalación)
7. [Conectar el IoT Box a Odoo.sh](#7-conectar-el-iot-box-a-odoosh)
8. [Configurar el POS para usar el IoT Box](#8-configurar-el-pos-para-usar-el-iot-box)
9. [Certificado SSL: opciones y consideraciones](#9-certificado-ssl-opciones-y-consideraciones)
10. [Mantenimiento y operación](#10-mantenimiento-y-operación)
11. [Solución de problemas](#11-solución-de-problemas)
12. [Compilar el .exe (para técnicos)](#12-compilar-el-exe-para-técnicos)

---

## 1. Arquitectura del sistema

```
 +------------------+          HTTPS / WebSocket
 |  Odoo.sh (cloud) | <------------------------------------+
 +------------------+                                      |  outbound
          | Odoo RPC                                       |
          |                                                |
 +--------+-----------------------------------------------+--------+
 |  PC Windows (IoT Box)                                            |
 |                                                                  |
 |  +-----------+     +--------------------------------------+      |
 |  |   Nginx   |     |  Odoo IoT Process (odoo-server-17.0)|      |
 |  | :443 HTTPS+---->|  :8069  hw_drivers, hw_escpos, iot  +------+
 |  | :80  redir|     +------------------+-------------------+      |
 |  +-----------+                        |                          |
 |                          +-----------+-----------+               |
 |                          | Dispositivos fisicos  |               |
 |                          | (impresora, USB, etc) |               |
 |                          +---------------------- +               |
 +------------------------------------------------------------------+
          ^ LAN
          |
 +--------+---------+
 |  Terminal POS    |   browser -> https://IP-del-IoT-Box
 |  (navegador)     |
 +------------------+
```

**Componentes instalados:**

- **Odoo 17.0** — instalador oficial desde `nightly.odoo.com` (~300 MB).
  Se instala en `C:\Program Files\Odoo 17.0.<fecha>\`.
  Incluye Python, Nginx y NSSM (gestor de servicios Windows).
- **Servicio `odoo-server-17.0`** — proceso Odoo en modo IoT, sin base de datos local.
- **Servicio `odoo-server-17.0-nginx`** — Nginx como proxy HTTPS inverso.
- **Directorio `C:\odoo-iot\`** — solo logs, certificados SSL y archivos temporales.

**Flujo de comunicación:**

- El IoT Box inicia una conexión **outbound** hacia Odoo.sh (no necesita IP pública).
- Los terminales POS se conectan al IoT Box por la **LAN local** usando HTTPS.

---

## 2. Requisitos previos

### Hardware

| Componente | Mínimo | Recomendado |
|-----------|--------|-------------|
| CPU | 2 núcleos | 4 núcleos |
| RAM | 2 GB | 4 GB |
| Disco libre en C: | 3 GB | 10 GB |
| Red | Ethernet (LAN fija) | Ethernet Gigabit |

> **Importante:** Asigne IP estática o reserva DHCP al PC del IoT Box.
> Los terminales POS necesitan su IP para conectarse.

### Software del sistema

| Requisito | Versión | Notas |
|-----------|---------|-------|
| Windows | 10 (Build 17763) o Windows 11 | 64 bits obligatorio |
| PowerShell | 5.1+ | Incluido en Windows 10/11 |
| Acceso a internet | — | Para descarga del instalador (~300 MB) |

### Información necesaria antes de instalar

- [ ] URL de la instancia Odoo.sh (ej. `https://miempresa.odoo.com`)
- [ ] Token de emparejamiento IoT — se puede configurar después si no lo tiene aún
- [ ] Dispositivos físicos conectados al PC (impresora, lector, etc.)

---

## 3. Usar el instalador (.exe)

> Esta es la forma recomendada para usuarios no técnicos.

### 3.1 Obtener el instalador

Solicite al técnico el archivo **`OdooIoT-Installer.exe`** (y opcionalmente `config.json`).
Colóquelos en la misma carpeta en el equipo, por ejemplo `C:\Instalador-IoT\`.

### 3.2 Ejecutar el instalador

1. Haga **doble clic** en `OdooIoT-Installer.exe`.
2. Windows mostrará una ventana de seguridad (UAC) — haga clic en **Sí**.
3. Se abrirá una ventana negra con el asistente de instalación.

### 3.3 El asistente paso a paso

El asistente le hará **4 preguntas**. Presione **Enter** para aceptar el valor sugerido.

---

**Paso 1 — URL de Odoo.sh**
```
  URL de Odoo.sh []: https://miempresa.odoo.com
```
Ingrese la URL completa con `https://`. Si escribe algo incorrecto, el asistente
lo indicará y pedirá que lo corrija.

---

**Paso 2 — Token IoT**
```
  Token IoT (Enter para omitir):
```
Puede dejarlo en blanco ahora y configurarlo después desde la web del IoT Box.

---

**Paso 3 — Certificado SSL**
```
  Tipo de certificado SSL:
 *  [1] Auto-firmado  (recomendado — red interna, sin costo adicional)
     [2] Certificado propio  (necesita archivos .crt y .key)
  Opcion [1-2] (Enter = 1):
```
Para la mayoría de instalaciones, elija **1**.

---

**Paso 4 — Puertos de red**
```
  Puerto HTTPS (para terminales POS) [443]:
  Puerto interno de Odoo IoT [8069]:
```
Presione Enter en ambos para usar los valores por defecto.

---

**Confirmación final**

El asistente muestra un resumen y pide confirmación:
```
  Iniciar la instalacion? [S/n]:
```
Escriba **S** y presione Enter. La instalación tarda **10–20 minutos** según la
velocidad de internet (descarga ~300 MB).

---

### 3.4 Comportamiento ante instalación existente

Si Odoo 17.0 ya está instalado en el equipo, el instalador lo detecta y ofrece:

```
  +--------------------------------------------------+
  |  Se detecto una instalacion de Odoo 17 existente |
  +--------------------------------------------------+

  [OK] Odoo instalado en: C:\Program Files\Odoo 17.0.20250101
  [OK] Configuracion: ...\server\odoo.conf
  [i]  Servicio odoo-server-17.0 : Running

  Que desea hacer?
 *  [1] Reconfigurar como IoT Box (conserva el instalador de Odoo)
     [2] Reinstalar Odoo desde cero y reconfigurar
     [3] Actualizar solo URL y Token (rapido, sin reinstalar)
     [4] Salir sin cambios
```

| Opción | Qué hace | Tiempo |
|--------|----------|--------|
| 1 | Reconfigura `odoo.conf` sin volver a descargar Odoo | ~1 min |
| 2 | Desinstala y vuelve a instalar Odoo desde cero | 10–20 min |
| 3 | Solo actualiza URL y Token en `odoo.conf` y reinicia el servicio | <1 min |
| 4 | Sale sin cambios | — |

---

## 4. Uso avanzado — PowerShell directo

Para técnicos que prefieren ejecutar el script `.ps1` directamente.

### 4.1 Habilitar ejecución de scripts

Abrir PowerShell **como Administrador** y ejecutar:

```powershell
Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope LocalMachine
```

### 4.2 Modo interactivo (sin parámetros)

```powershell
cd C:\script_IOT_installer
.\install-odoo-iot.ps1
```

El asistente guía todo el proceso igual que el `.exe`.

### 4.3 Instalación con parámetros

```powershell
.\install-odoo-iot.ps1 `
    -OdooUrl  "https://miempresa.odoo.com" `
    -IoTToken "TU_TOKEN" `
    -SSL      selfsigned
```

### 4.4 Todos los parámetros disponibles

| Parámetro | Default | Descripción |
|-----------|---------|-------------|
| `-ConfigFile` | (auto) | Ruta a `config.json` personalizado |
| `-OdooUrl` | (wizard) | URL completa de la instancia Odoo.sh |
| `-IoTToken` | `""` | Token de emparejamiento IoT (opcional) |
| `-WorkDir` | `C:\odoo-iot` | Directorio para logs, certs y temporales |
| `-HttpsPort` | `443` | Puerto HTTPS para terminales POS |
| `-IoTPort` | `8069` | Puerto HTTP interno del proceso Odoo |
| `-SSL` | `selfsigned` | `selfsigned` o `custom` |
| `-CertFile` | — | Ruta al certificado (.crt/.pem), si SSL=custom |
| `-KeyFile` | — | Ruta a la clave privada (.key/.pem), si SSL=custom |
| `-CertCN` | hostname | CN del certificado auto-firmado |
| `-Force` | false | Fuerza reinstalación ignorando instalación existente |
| `-Proxy` | `""` | Proxy HTTP/HTTPS para descargas corporativas |

> **Nota:** `-OdooVersion` no existe — la versión está fijada a **17.0**.

---

## 5. Configuración mediante config.json

Coloque un archivo `config.json` en la **misma carpeta** que el `.exe` o el `.ps1`.
El instalador lo detecta automáticamente al iniciarse.

Plantilla:

```json
{
  "OdooUrl":   "https://miempresa.odoo.com",
  "IoTToken":  "",
  "WorkDir":   "C:\\odoo-iot",
  "HttpsPort": 443,
  "IoTPort":   8069,
  "SSL":       "selfsigned",
  "CertFile":  "",
  "KeyFile":   "",
  "CertCN":    "",
  "Proxy":     ""
}
```

**Todos los campos son opcionales.** Si `OdooUrl` está configurado, el instalador
salta al resumen directamente. Si falta, ejecuta el asistente.

---

## 6. Verificar la instalación

### 6.1 Verificar servicios Windows

```powershell
Get-Service "odoo-server-17.0", "odoo-server-17.0-nginx" |
    Select-Object Name, Status, StartType
```

Resultado esperado:

```
Name                    Status  StartType
----                    ------  ---------
odoo-server-17.0        Running Automatic
odoo-server-17.0-nginx  Running Automatic
```

### 6.2 Verificar acceso web

Abrir un navegador en el mismo PC y navegar a:

```
https://localhost
```

Debe aparecer la **homepage del IoT Box de Odoo** con:
- Estado de conexión a Odoo.sh
- Lista de dispositivos detectados
- Formulario para configurar el servidor

> Si usó certificado auto-firmado, el navegador mostrará una advertencia.
> Haga clic en **Avanzado** > **Continuar de todos modos**.

### 6.3 Verificar desde otro PC de la red

```
https://192.168.1.XXX
```

(Reemplazar con la IP estática del PC del IoT Box.)

### 6.4 Ver logs

```powershell
# Log principal de Odoo IoT
Get-Content "C:\odoo-iot\logs\odoo-iot.log" -Tail 30

# Log de Nginx
Get-Content "C:\odoo-iot\logs\nginx-error.log" -Tail 20

# Seguimiento en tiempo real
Get-Content "C:\odoo-iot\logs\odoo-iot.log" -Tail 10 -Wait
```

---

## 7. Conectar el IoT Box a Odoo.sh

### 7.1 Obtener el token de emparejamiento

1. Iniciar sesión en su instancia Odoo.sh.
2. Ir al módulo **IoT** (si no está instalado: Ajustes > Aplicaciones > buscar "IoT").
3. Clic en **IoT Boxes** > **Conectar**.
4. Se muestra el token de emparejamiento.

### 7.2 Configurar el IoT Box

**Opción A — Vía web UI (recomendada):**

1. Abrir `https://<IP-del-IoT-Box>` en un navegador.
2. En **Configuración del servidor**, ingresar URL y Token.
3. Clic en **Conectar**.

**Opción B — Con el instalador (más rápido si ya está instalado):**

Re-ejecutar el `.exe` y elegir opción **3 — Actualizar solo URL y Token**.

**Opción C — Manual:**

Localizar `odoo.conf` dentro del directorio de instalación
(`C:\Program Files\Odoo 17.0.*\server\odoo.conf` o la ruta reportada al instalar):

```powershell
# Editar odoo.conf con Notepad
notepad "C:\Program Files\Odoo 17.0.20250101\server\odoo.conf"
```

Modificar las líneas:
```ini
odoo_url  = https://miempresa.odoo.com
iot_token = TU_TOKEN_AQUI
```

Luego reiniciar:
```powershell
Restart-Service "odoo-server-17.0"
```

### 7.3 Verificar conexión en Odoo.sh

En Odoo.sh > módulo **IoT** > **IoT Boxes** — el IoT Box debe aparecer con estado
**Conectado** (punto verde).

---

## 8. Configurar el POS para usar el IoT Box

### 8.1 Activar IoT Box en la configuración del POS

1. En Odoo.sh ir a **Punto de Venta** > **Configuración** > **Ajustes**.
2. Seleccionar el POS que usará el IoT Box.
3. Sección **Dispositivos conectados** > **IoT Box**:
   - Activar el toggle.
   - Clic en **Agregar un IoT Box**.
   - Seleccionar el IoT Box de la lista.
4. **Guardar**.

### 8.2 Detección automática de dispositivos

Una vez conectado, Odoo detecta los dispositivos automáticamente:

| Dispositivo | Acción |
|-------------|--------|
| Impresora de recibos | Seleccionar desde lista de dispositivos IoT |
| Lector de código de barras | Seleccionar desde lista de dispositivos IoT |
| Báscula | Seleccionar desde lista de dispositivos IoT |
| Pantalla de cliente | Seleccionar desde lista de dispositivos IoT |

> Si un dispositivo no aparece, verificar que está físicamente conectado y
> reiniciar `odoo-server-17.0` (`Restart-Service "odoo-server-17.0"`).

---

## 9. Certificado SSL: opciones y consideraciones

### 9.1 Certificado auto-firmado (red interna)

**Pros:** Sin costo, instalación inmediata.
**Contras:** El navegador muestra advertencia de seguridad.

Para eliminar la advertencia en los terminales POS (ejecutar en cada terminal como Administrador):

```powershell
Import-Certificate `
    -FilePath "\\<IP-IoT-Box>\c$\odoo-iot\certs\server.crt" `
    -CertStoreLocation "Cert:\LocalMachine\Root"
```

### 9.2 Certificado personalizado

```powershell
.\install-odoo-iot.ps1 `
    -OdooUrl  "https://miempresa.odoo.com" `
    -SSL      custom `
    -CertFile "C:\certs\iot-box.crt" `
    -KeyFile  "C:\certs\iot-box.key"
```

### 9.3 Renovar el certificado

```powershell
Stop-Service "odoo-server-17.0-nginx"
Copy-Item "C:\nuevos-certs\server.crt" "C:\odoo-iot\certs\server.crt" -Force
Copy-Item "C:\nuevos-certs\server.key" "C:\odoo-iot\certs\server.key" -Force
Start-Service "odoo-server-17.0-nginx"
```

---

## 10. Mantenimiento y operación

### 10.1 Comandos de gestión de servicios

```powershell
# Estado
Get-Service "odoo-server-17.0", "odoo-server-17.0-nginx"

# Reiniciar todo
Restart-Service "odoo-server-17.0", "odoo-server-17.0-nginx"

# Detener
Stop-Service "odoo-server-17.0", "odoo-server-17.0-nginx"

# Iniciar
Start-Service "odoo-server-17.0", "odoo-server-17.0-nginx"

# Log en tiempo real
Get-Content "C:\odoo-iot\logs\odoo-iot.log" -Tail 20 -Wait
```

### 10.2 Actualizar el token de emparejamiento

**Método rápido:** Re-ejecutar el instalador y elegir opción **3**.

**Método manual:**
```powershell
# Localizar odoo.conf (la ruta exacta aparece en los logs de instalacion)
$conf = Get-ChildItem "C:\Program Files\Odoo 17*" -Filter "odoo.conf" -Recurse |
        Select-Object -First 1 -ExpandProperty FullName
(Get-Content $conf) -replace "^iot_token\s*=.*", "iot_token = NUEVO_TOKEN" |
    Set-Content $conf
Restart-Service "odoo-server-17.0"
```

### 10.3 Actualizar Odoo 17.0

Para actualizar a una versión nightly más reciente, re-ejecute el instalador y
elija la opción **2 — Reinstalar Odoo desde cero**. El instalador descargará
el último `odoo_17.0.latest.exe` de `nightly.odoo.com`.

### 10.4 Estructura de directorios

```
C:\Program Files\Odoo 17.0.<fecha>\    <- Instalacion oficial de Odoo
    python\                            <- Python incluido
    nginx\                             <- Nginx incluido
    nssm\win64\                        <- NSSM incluido
    server\
        odoo.conf                      <- Configuracion de Odoo IoT (*)
        odoo\addons\                   <- Modulos de Odoo
        addons\                        <- Modulos extra

C:\odoo-iot\                           <- Directorio de trabajo del instalador
    certs\
        server.crt                     <- Certificado SSL publico
        server.key                     <- Clave privada SSL
        thumbprint.txt                 <- Thumbprint (cert auto-firmado)
    logs\
        install.log                    <- Log de instalacion
        odoo-iot.log                   <- Log del proceso Odoo IoT
        nginx-access.log               <- Peticiones HTTP/HTTPS
        nginx-error.log                <- Errores de Nginx
    tmp\                               <- Archivos temporales (descartables)

(*) El instalador hace backup del odoo.conf original antes de modificarlo.
    El backup se guarda como odoo.conf.bak-YYYYMMDD-HHmmss
```

---

## 11. Solución de problemas

### El servicio no arranca

```powershell
# Ver eventos del servicio
Get-EventLog -LogName Application -Source "odoo-server-17.0" -Newest 10

# Ver log de Odoo
Get-Content "C:\odoo-iot\logs\odoo-iot.log" -Tail 40

# Probar Odoo manualmente para ver el error directamente:
$odooBin = Get-ChildItem "C:\Program Files\Odoo 17*" -Filter "odoo-bin" -Recurse |
           Select-Object -First 1 -ExpandProperty FullName
$pythonExe = Get-ChildItem "C:\Program Files\Odoo 17*" -Filter "python.exe" -Recurse |
             Select-Object -First 1 -ExpandProperty FullName
& $pythonExe $odooBin --config "C:\Program Files\Odoo 17.0*\server\odoo.conf"
```

---

### Puerto 443 en uso

```powershell
netstat -ano | findstr ":443"
Get-Process -Id <PID>
```

Si es IIS u otro servidor web, reinstale con `-HttpsPort 8443`.

---

### IoT Box no aparece en Odoo.sh

1. Verificar que el servicio `odoo-server-17.0` está corriendo.
2. Verificar que la URL en `odoo.conf` es correcta (con `https://`, sin barra final).
3. Verificar conectividad:
   ```powershell
   Test-NetConnection -ComputerName miempresa.odoo.com -Port 443
   ```
4. Verificar que el token no ha expirado en Odoo.sh.
5. Revisar logs:
   ```powershell
   Select-String "error|token|auth" "C:\odoo-iot\logs\odoo-iot.log" |
       Select-Object -Last 20
   ```

---

### Un dispositivo no aparece en Odoo

1. Verificar que el dispositivo está conectado físicamente al PC del IoT Box.
2. Reiniciar el servicio y esperar ~30 segundos:
   ```powershell
   Restart-Service "odoo-server-17.0"
   ```
3. Refrescar la lista en Odoo > IoT > Dispositivos.

---

### El POS no puede conectar al IoT Box

1. Verificar ping desde el terminal: `ping 192.168.1.XXX`
2. Verificar que el puerto 443 está permitido en el firewall del IoT Box.
3. Abrir `https://192.168.1.XXX` directamente desde el terminal POS.
4. Si usa certificado auto-firmado, importarlo en el terminal (ver sección 9.1).

---

### Reinstalar desde cero

**Método rápido:** Re-ejecutar el instalador y elegir opción **2 — Reinstalar desde cero**.

**Método manual:**
```powershell
# Detener y eliminar servicios
Stop-Service "odoo-server-17.0", "odoo-server-17.0-nginx" -Force -ErrorAction SilentlyContinue
$nssm = Get-ChildItem "C:\Program Files\Odoo 17*" -Filter "nssm.exe" -Recurse |
        Select-Object -First 1 -ExpandProperty FullName
if ($nssm) {
    & $nssm remove "odoo-server-17.0"       confirm
    & $nssm remove "odoo-server-17.0-nginx" confirm
}

# Desinstalar Odoo via uninstaller oficial
$uninstall = Get-ChildItem "C:\Program Files\Odoo 17*" -Filter "Uninstall.exe" |
             Select-Object -First 1 -ExpandProperty FullName
if ($uninstall) { Start-Process $uninstall -ArgumentList "/S" -Wait }

# Eliminar directorio de trabajo
Remove-Item "C:\odoo-iot" -Recurse -Force -ErrorAction SilentlyContinue

# Volver a ejecutar el instalador
```

---

## 12. Compilar el .exe (para técnicos)

El archivo `build-exe.ps1` compila el script PowerShell en un `.exe` distribuible.

### Requisitos

- PowerShell 5.1+
- Acceso a internet (descarga PS2EXE de PowerShell Gallery la primera vez)

### Pasos

```powershell
# Ejecutar como Administrador o usuario con permisos de instalacion de modulos
cd C:\script_IOT_installer
.\build-exe.ps1
```

El script:
1. Instala automáticamente el módulo **PS2EXE** si no está presente.
2. Compila `install-odoo-iot.ps1` → `OdooIoT-Installer.exe` (x64, con manifiesto UAC).
3. Informa tamaño y ubicación del `.exe` generado.

### Distribución

Para entregar el instalador a un cliente, copiar:

```
OdooIoT-Installer.exe    <- Instalador principal (doble clic, acepta UAC)
config.json              <- Opcional: pre-configurar URL, token, etc.
```

---

## Referencias

- [Documentación oficial IoT Box — Odoo 17](https://www.odoo.com/documentation/17.0/es_419/applications/general/iot.html)
- [Instalación IoT Box en Windows — Odoo 17](https://www.odoo.com/documentation/17.0/es_419/applications/general/iot/windows_iot.html)
- [Página de descarga oficial de Odoo](https://www.odoo.com/es/page/download)
- [NSSM — Non-Sucking Service Manager](https://nssm.cc/)
- [PS2EXE — PowerShell a EXE](https://github.com/MScholtes/PS2EXE)
