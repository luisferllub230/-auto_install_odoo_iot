#Requires -Version 5.1

<#
.SYNOPSIS
    Instalador completamente automatico de Odoo 17.0 IoT Box para Windows.

.DESCRIPTION
    Descarga el instalador oficial de Odoo 17.0, lo instala en silencio,
    configura odoo.conf en modo IoT (sin base de datos local), instala Nginx
    y Ghostscript, y lo conecta a una instancia Odoo.sh.

.PARAMETER OdooUrl
    URL de la instancia Odoo.sh. Ejemplo: https://miempresa.odoo.com

.PARAMETER IoTToken
    Token de emparejamiento IoT (se puede configurar despues).

.PARAMETER ConfigFile
    Ruta al JSON de configuracion.

.PARAMETER WorkDir
    Directorio para logs y temporales. Default: C:\odoo-iot

.PARAMETER InstallDir
    Directorio donde instalar Odoo. Default: C:\odoo

.PARAMETER Force
    Reinstalar aunque Odoo ya este instalado.

.PARAMETER Proxy
    Proxy HTTP/HTTPS para descargas corporativas.
#>

[CmdletBinding()]
param(
    [string]$ConfigFile  = "",
    [string]$OdooUrl     = "",
    [string]$IoTToken    = "",
    [string]$WorkDir     = "C:\odoo-iot",
    [string]$InstallDir  = "C:\odoo",
    [switch]$Force,
    [string]$Proxy       = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$ProgressPreference    = "SilentlyContinue"

# --------------------------------------------------
# CONSTANTES
# --------------------------------------------------
$ODOO_SVC_NAME      = "odoo-server-17.0"
$ODOO_INSTALLER_URL = "https://nightly.odoo.com/17.0/nightly/exe/odoo_17.0.latest.exe"
$NGINX_VERSION      = "nginx-1.22.0"
$NGINX_URL          = "https://nginx.org/download/nginx-1.22.0.zip"
$GS_FILENAME        = "gs10012w64.exe"
$GS_URL             = "https://github.com/ArtifexSoftware/ghostpdl-downloads/releases/download/gs10012/$GS_FILENAME"

$script:Cfg = @{
    OdooUrl    = $OdooUrl
    IoTToken   = $IoTToken
    WorkDir    = $WorkDir.TrimEnd('\')
    InstallDir = $InstallDir.TrimEnd('\')
    Force      = $Force.IsPresent
    Proxy      = $Proxy
}

$script:P  = @{}
$script:OI = @{}

# --------------------------------------------------
# RUTAS DE TRABAJO
# --------------------------------------------------
function Initialize-WorkPaths {
    $d = $script:Cfg.WorkDir
    $script:P = @{
        WorkDir = $d
        LogFile = "$d\install.log"
        LogDir  = "$d\logs"
        TmpDir  = "$d\tmp"
        DataDir = "$d\data"
    }
}
Initialize-WorkPaths

# --------------------------------------------------
# LOGGING
# --------------------------------------------------
function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $ts   = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line = "[$ts][$Level] $Message"
    if ($script:P.LogFile -and (Test-Path $script:P.LogFile)) {
        try { Add-Content $script:P.LogFile $line -ErrorAction SilentlyContinue } catch {}
    }
    switch ($Level) {
        "ERROR" { Write-Host $line -ForegroundColor Red }
        "WARN"  { Write-Host $line -ForegroundColor Yellow }
        "OK"    { Write-Host $line -ForegroundColor Green }
        default { Write-Host $line }
    }
}

function Write-Step {
    param([string]$Title, [int]$Num = 0, [int]$Of = 0)
    $header = if ($Num -gt 0) { "[$Num/$Of] $Title" } else { $Title }
    Write-Host ""
    Write-Host ("-" * 60) -ForegroundColor Cyan
    Write-Host "  $header" -ForegroundColor Cyan
    Write-Host ("-" * 60) -ForegroundColor Cyan
    Write-Host ""
    Write-Log "PASO: $Title"
}

function Exit-Fatal {
    param([string]$Message)
    Write-Log $Message "ERROR"
    Write-Host ""
    Write-Host "  !! ERROR: $Message" -ForegroundColor Red
    if ($script:P.LogFile -and (Test-Path $script:P.LogFile)) {
        Write-Host "  Log: $($script:P.LogFile)" -ForegroundColor DarkGray
    }
    Write-Host ""
    Write-Host "  Presione Enter para salir..." -ForegroundColor Gray
    try { $null = Read-Host } catch {}
    exit 1
}

# --------------------------------------------------
# HELPERS
# --------------------------------------------------
function Invoke-Download {
    param([string]$Url, [string]$OutFile, [string]$Label = "")
    $name   = if ($Label) { $Label } else { Split-Path $Url -Leaf }
    $params = @{ Uri = $Url; OutFile = $OutFile; UseBasicParsing = $true }
    if ($script:Cfg.Proxy) {
        $params.Proxy = $script:Cfg.Proxy
        $params.ProxyUseDefaultCredentials = $true
    }
    Write-Log "Descargando $name ..."
    try {
        Invoke-WebRequest @params
        $sizeMB = [math]::Round((Get-Item $OutFile).Length / 1MB, 1)
        Write-Log "Descarga completada: $name ($sizeMB MB)" "OK"
    }
    catch { Exit-Fatal "Error al descargar $name : $_" }
}

function Test-OdooUrl {
    param([string]$v)
    if ([string]::IsNullOrWhiteSpace($v)) { return $false }
    if ($v -match "\s") { return $false }
    return $v -match "^https?://.+\..+"
}

function Read-Input {
    param(
        [string]$Prompt,
        [string]$Default    = "",
        [scriptblock]$Valid = { param($v) $true },
        [string]$ErrMsg     = "Valor no valido.",
        [switch]$AllowEmpty
    )
    while ($true) {
        $hint = if ($Default) { " [$Default]" } else { "" }
        $raw  = Read-Host "  $Prompt$hint"
        if ([string]::IsNullOrWhiteSpace($raw)) {
            if (-not [string]::IsNullOrWhiteSpace($Default)) { $raw = $Default }
            elseif ($AllowEmpty) { return "" }
            else { Write-Host "  [!] Campo obligatorio." -ForegroundColor Red; continue }
        }
        if (& $Valid $raw) { return $raw }
        Write-Host "  [!] $ErrMsg" -ForegroundColor Red
    }
}

# --------------------------------------------------
# JSON CONFIG
# --------------------------------------------------
function Import-JsonConfig {
    param([string]$FilePath)
    if (-not (Test-Path $FilePath)) { return $false }
    try {
        $j = Get-Content $FilePath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($j.PSObject.Properties['OdooUrl']    -and $j.OdooUrl)    { $script:Cfg.OdooUrl    = $j.OdooUrl }
        if ($j.PSObject.Properties['IoTToken'])                      { $script:Cfg.IoTToken   = $j.IoTToken }
        if ($j.PSObject.Properties['WorkDir']    -and $j.WorkDir)    { $script:Cfg.WorkDir    = $j.WorkDir.TrimEnd('\') }
        if ($j.PSObject.Properties['InstallDir'] -and $j.InstallDir) { $script:Cfg.InstallDir = $j.InstallDir.TrimEnd('\') }
        if ($j.PSObject.Properties['Proxy']      -and $j.Proxy)      { $script:Cfg.Proxy      = $j.Proxy }
        Initialize-WorkPaths
        Write-Host "  Configuracion cargada desde: $FilePath" -ForegroundColor Green
        return $true
    }
    catch {
        Write-Host "  [!] No se pudo leer config.json: $_" -ForegroundColor Yellow
        return $false
    }
}

# --------------------------------------------------
# DETECTAR INSTALACION DE ODOO 17
# --------------------------------------------------
function Find-OdooInstall {
    if (Test-Path "$($script:Cfg.InstallDir)\python\python.exe") {
        return Build-InstallInfo $script:Cfg.InstallDir
    }

    foreach ($rp in @(
        "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )) {
        $key = Get-ItemProperty $rp -ErrorAction SilentlyContinue |
            Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -match "^Odoo 17" } |
            Sort-Object { $_.DisplayVersion } -Descending |
            Select-Object -First 1
        if ($key -and $key.InstallLocation) {
            return Build-InstallInfo $key.InstallLocation.TrimEnd('\')
        }
    }

    foreach ($d in @("C:\odoo", "C:\Odoo")) {
        if (Test-Path "$d\python\python.exe") { return Build-InstallInfo $d }
    }
    $pf = Get-ChildItem "C:\Program Files" -Filter "Odoo 17*" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($pf) { return Build-InstallInfo $pf.FullName }

    return $null
}

function Build-InstallInfo {
    param([string]$Dir)
    return @{
        Dir       = $Dir
        SvcName   = $ODOO_SVC_NAME
        PythonExe = "$Dir\python\python.exe"
        OdooBin   = "$Dir\server\odoo-bin"
        NssmExe   = "$Dir\nssm\win64\nssm.exe"
        ConfFile  = Find-OdooConfFile $Dir
        NginxDir  = "$Dir\nginx"
        GsDir     = "$Dir\Ghostscript"
    }
}

function Find-OdooConfFile {
    param([string]$Dir)
    $nssmExe = "$Dir\nssm\win64\nssm.exe"
    if (Test-Path $nssmExe) {
        try {
            $params = & $nssmExe get $ODOO_SVC_NAME AppParameters 2>&1
            if ($params -match '--config\s+"?([^"]+\.conf)"?') {
                $p = $Matches[1]
                if (Test-Path $p) { return $p }
            }
        } catch {}
    }
    foreach ($c in @(
        "$Dir\server\odoo.conf",
        "$Dir\server\.odoo\odoo.conf",
        "$env:PROGRAMDATA\Odoo\odoo.conf",
        "$Dir\odoo.conf"
    )) {
        if (Test-Path $c) { return $c }
    }
    return $null
}

function Get-AddonsPath {
    param([string]$Dir)
    $paths = @()
    foreach ($c in @(
        "$Dir\server\odoo\addons",
        "$Dir\server\addons",
        "$Dir\addons"
    )) {
        if (Test-Path $c) {
            $paths += $c
            Write-Log "addons dir encontrado: $c" "OK"
        }
    }
    if ($paths.Count -eq 0) {
        $found = Get-ChildItem $Dir -Directory -Filter "addons" -Recurse -Depth 4 -ErrorAction SilentlyContinue |
            Where-Object { Test-Path "$($_.FullName)\web" } |
            Select-Object -First 2 |
            ForEach-Object { $_.FullName }
        if ($found) { $paths = @($found) }
    }
    return ($paths -join ",")
}

function Find-NginxDir {
    param([string]$InstallDir)
    $d = Get-ChildItem $InstallDir -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^nginx' } |
        Select-Object -First 1
    if ($d) { return $d.FullName }
    return $null
}

# --------------------------------------------------
# DETECCION / MANEJO DE INSTALACION EXISTENTE
# --------------------------------------------------
function Invoke-ExistingCheck {
    $install = Find-OdooInstall
    $svc     = Get-Service $ODOO_SVC_NAME -ErrorAction SilentlyContinue

    if (-not $install -and -not $svc) { return "fresh" }

    Write-Host ""
    Write-Host "  Odoo 17 ya instalado en: $(if ($install) { $install.Dir } else { 'desconocido' })" -ForegroundColor Green
    if ($svc) {
        $color = if ($svc.Status -eq "Running") { "Green" } else { "Yellow" }
        Write-Host "  Servicio $ODOO_SVC_NAME : $($svc.Status)" -ForegroundColor $color
    }

    if ($script:Cfg.Force) {
        Write-Log "Modo Force: reinstalando Odoo desde cero..." "WARN"
        Remove-OdooInstall $install
        return "fresh"
    }

    return "running"
}

function Remove-OdooInstall {
    param([hashtable]$Install)
    Write-Log "Eliminando instalacion existente..."

    foreach ($svcName in @($ODOO_SVC_NAME, "${ODOO_SVC_NAME}-nginx")) {
        $s = Get-Service $svcName -ErrorAction SilentlyContinue
        if (-not $s) { continue }
        Stop-Service $svcName -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
        if ($Install -and $Install.NssmExe -and (Test-Path $Install.NssmExe)) {
            & $Install.NssmExe remove $svcName confirm 2>&1 | Out-Null
        } else {
            sc.exe delete $svcName 2>&1 | Out-Null
        }
        Write-Log "Servicio $svcName eliminado."
    }

    if ($Install) {
        $uninstaller = "$($Install.Dir)\Uninstall.exe"
        if (Test-Path $uninstaller) {
            Write-Log "Ejecutando desinstalador oficial..."
            Start-Process $uninstaller -ArgumentList "/S" -Wait
        }
        if (Test-Path $Install.Dir) {
            Remove-Item $Install.Dir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    foreach ($rule in @("Odoo IoT HTTP","Odoo IoT HTTPS","Odoo IoT interno","Odoo IoT longpolling")) {
        Remove-NetFirewallRule -DisplayName $rule -ErrorAction SilentlyContinue
    }
    Write-Log "Instalacion anterior eliminada." "OK"
}

# --------------------------------------------------
# MODO RAPIDO: SOLO URL Y TOKEN
# --------------------------------------------------
function Invoke-ConfigOnlyUpdate {
    Write-Step "Actualizar URL y Token"

    $install = Find-OdooInstall
    if (-not $install -or -not $install.ConfFile) {
        Exit-Fatal "No se encontro la instalacion de Odoo 17.0."
    }

    if ($script:Cfg.OdooUrl) {
        Write-Host "  Usando configuracion pre-cargada:" -ForegroundColor Green
        Write-Host "    URL   : $($script:Cfg.OdooUrl)" -ForegroundColor White
        Write-Host "    Token : $(if ($script:Cfg.IoTToken) { 'Configurado' } else { 'No configurado' })" -ForegroundColor White
    } else {
        Write-Host "  Enter para mantener el valor actual." -ForegroundColor Gray
        Write-Host ""
        $script:Cfg.OdooUrl = Read-Input `
            -Prompt  "URL de Odoo.sh" `
            -Default $script:Cfg.OdooUrl `
            -Valid   { param($v) Test-OdooUrl $v } `
            -ErrMsg  "URL invalida. Ejemplo: https://miempresa.odoo.com"
        $hint = if ($script:Cfg.IoTToken) { " (Enter para mantener)" } else { " (Enter para omitir)" }
        $rawToken = Read-Host "  Token IoT$hint"
        if (-not [string]::IsNullOrWhiteSpace($rawToken)) { $script:Cfg.IoTToken = $rawToken }
    }

    $script:OI = $install
    Write-IoTConf
    Install-Nginx
    Install-Ghostscript
    Restart-IoTService

    Write-Host ""
    Write-Host "  Configuracion actualizada." -ForegroundColor Green
    Show-IoTInfo
}

# --------------------------------------------------
# ASISTENTE INTERACTIVO
# --------------------------------------------------
function Invoke-Wizard {
    Write-Step "Configuracion de Odoo.sh" -Num 1 -Of 2
    Write-Host "  URL de su instancia Odoo.sh (ej: https://miempresa.odoo.com)" -ForegroundColor Gray
    Write-Host ""
    $script:Cfg.OdooUrl = Read-Input `
        -Prompt  "URL de Odoo.sh" `
        -Default $script:Cfg.OdooUrl `
        -Valid   { param($v) Test-OdooUrl $v } `
        -ErrMsg  "URL invalida. Debe comenzar con https:// o http://"

    Write-Step "Token de emparejamiento IoT" -Num 2 -Of 2
    Write-Host "  En Odoo: modulo IoT > IoT Boxes > Conectar." -ForegroundColor Gray
    Write-Host "  Puede omitirlo y configurarlo despues desde la pagina del IoT Box." -ForegroundColor DarkGray
    Write-Host ""
    $hint = if ($script:Cfg.IoTToken) { " (Enter para mantener)" } else { " (Enter para omitir)" }
    $rawToken = Read-Host "  Token IoT$hint"
    if (-not [string]::IsNullOrWhiteSpace($rawToken)) { $script:Cfg.IoTToken = $rawToken }
}

# --------------------------------------------------
# RESUMEN
# --------------------------------------------------
function Show-Summary {
    $sep = "=" * 60
    Write-Host ""
    Write-Host "  $sep" -ForegroundColor Cyan
    Write-Host "  RESUMEN DE INSTALACION" -ForegroundColor Cyan
    Write-Host "  $sep" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  Odoo version    : 17.0 (nightly oficial)" -ForegroundColor White
    Write-Host "  Directorio      : $($script:Cfg.InstallDir)" -ForegroundColor White
    Write-Host "  Logs / Trabajo  : $($script:Cfg.WorkDir)" -ForegroundColor White
    Write-Host ""
    Write-Host "  Componentes a instalar:" -ForegroundColor Yellow
    Write-Host "    - Odoo Server 17.0 (~300 MB)" -ForegroundColor White
    Write-Host "    - Nginx 1.22.0 (proxy HTTPS)" -ForegroundColor White
    Write-Host "    - Ghostscript 10.01.2 (impresion PDF)" -ForegroundColor White
    Write-Host ""
    Write-Host "  El proceso es completamente automatico (~15-25 min)." -ForegroundColor DarkGray
    Write-Host "  $sep" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  Iniciando instalacion automatica..." -ForegroundColor Green
    return $true
}

# --------------------------------------------------
# VERIFICACIONES PREVIAS
# --------------------------------------------------
function Invoke-PreflightChecks {
    Write-Step "Verificaciones previas"

    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
               ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) { Exit-Fatal "Debe ejecutarse como Administrador." }
    Write-Log "Administrador: OK" "OK"

    $os    = Get-CimInstance Win32_OperatingSystem
    $build = [int]$os.BuildNumber
    if ($build -lt 17763) { Exit-Fatal "Se requiere Windows 10 Build 17763 o posterior." }
    Write-Log "OS: $($os.Caption) (Build $build)" "OK"

    $drv = Get-PSDrive "C" -ErrorAction SilentlyContinue
    if ($drv) {
        $freeGB = [math]::Round($drv.Free / 1GB, 1)
        if ($freeGB -lt 4) { Exit-Fatal "Espacio insuficiente en C: ($freeGB GB libres, necesita 4 GB)" }
        Write-Log "Espacio libre en C: $freeGB GB" "OK"
    }

    if ($script:Cfg.OdooUrl) {
        Write-Log "Verificando conectividad con $($script:Cfg.OdooUrl) ..."
        try {
            Invoke-WebRequest -Uri $script:Cfg.OdooUrl -Method Head -TimeoutSec 10 -UseBasicParsing -ErrorAction Stop | Out-Null
            Write-Log "Odoo.sh accesible." "OK"
        }
        catch { Write-Log "No se pudo alcanzar $($script:Cfg.OdooUrl) (verificar conexion a internet)." "WARN" }
    }

    Write-Log "Preflight OK." "OK"
}

# --------------------------------------------------
# DIRECTORIOS DE TRABAJO
# --------------------------------------------------
function Initialize-WorkDirectories {
    foreach ($d in @($script:P.WorkDir, $script:P.LogDir, $script:P.TmpDir, $script:P.DataDir)) {
        if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }
    if (-not (Test-Path $script:P.LogFile)) {
        New-Item -ItemType File -Path $script:P.LogFile -Force | Out-Null
    }
    Write-Log "Directorio de trabajo: $($script:P.WorkDir)"
}

# --------------------------------------------------
# INSTALAR ODOO 17 EN SILENCIO
# --------------------------------------------------
function Install-OdooOfficial {
    Write-Step "Descarga e instalacion de Odoo 17.0"

    $existing = Find-OdooInstall
    if ($existing -and (Test-Path $existing.PythonExe) -and -not $script:Cfg.Force) {
        Write-Log "Odoo 17.0 ya instalado en: $($existing.Dir)" "OK"
        Write-Host "  Odoo 17.0 ya instalado - se omite la descarga." -ForegroundColor Green
        return $existing
    }

    $installer = "$($script:P.TmpDir)\odoo-17-installer.exe"
    Write-Host "  Descargando instalador oficial (~300 MB)..." -ForegroundColor Yellow
    Invoke-Download $ODOO_INSTALLER_URL $installer "Odoo 17.0"

    Write-Host ""
    Write-Host "  Instalando Odoo 17.0 en silencio en $($script:Cfg.InstallDir) ..." -ForegroundColor Yellow
    Write-Host "  Esto puede tardar 5-10 minutos. No cierre esta ventana." -ForegroundColor DarkGray
    Write-Log "Iniciando instalacion silenciosa..."

    $p = Start-Process $installer -ArgumentList "/S /D=$($script:Cfg.InstallDir)" -Wait -PassThru
    Write-Log "Instalador termino con codigo: $($p.ExitCode)"

    Start-Sleep -Seconds 8

    $install = Find-OdooInstall
    if (-not $install) {
        Write-Log "No se encontro en $($script:Cfg.InstallDir), buscando en otras rutas..." "WARN"
        $script:Cfg.InstallDir = "C:\Program Files"
        $install = Find-OdooInstall
    }

    if (-not $install) {
        Exit-Fatal "No se encontro la instalacion de Odoo 17.0 despues del instalador."
    }

    Write-Log "Odoo 17.0 instalado en: $($install.Dir)" "OK"
    return $install
}

# --------------------------------------------------
# ESCRIBIR ODOO.CONF COMPLETO PARA MODO IOT
# --------------------------------------------------
function Write-IoTConf {
    Write-Step "Configurando Odoo en modo IoT"

    $confFile = $script:OI.ConfFile
    if (-not $confFile) {
        $confFile = "$($script:OI.Dir)\server\odoo.conf"
        $confDir  = Split-Path $confFile
        if (-not (Test-Path $confDir)) { New-Item -ItemType Directory $confDir -Force | Out-Null }
        Write-Log "odoo.conf no encontrado - se creara en: $confFile" "WARN"
    }

    if (Test-Path $confFile) {
        $backup = "$confFile.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Copy-Item $confFile $backup -ErrorAction SilentlyContinue
        Write-Log "Backup: $backup"
    }

    $addonsPath = Get-AddonsPath -Dir $script:OI.Dir
    if (-not $addonsPath) {
        $addonsPath = "$($script:OI.Dir)\server\odoo\addons,$($script:OI.Dir)\server\addons"
        Write-Log "addons_path no detectado automaticamente - usando valor por defecto." "WARN"
    }
    Write-Log "addons_path: $addonsPath"

    # bin_path para wkhtmltopdf (necesario para impresion de PDF)
    $binPath = "$($script:OI.Dir)\thirdparty"
    if (-not (Test-Path $binPath)) { $binPath = "" }

    $conf = "[options]`n"
    $conf += "addons_path         = $addonsPath`n"
    if ($binPath) { $conf += "bin_path            = $binPath`n" }
    $conf += "server_wide_modules = hw_drivers,hw_posbox_homepage,hw_escpos,web`n"
    $conf += "xmlrpc_port         = 8069`n"
    $conf += "longpolling_port    = 8072`n"
    $conf += "logfile             = $($script:P.LogDir)\odoo-iot.log`n"
    $conf += "log_level           = warn`n"
    $conf += "log_handler         = :WARNING`n"
    $conf += "data_dir            = $($script:P.DataDir)`n"
    $conf += "db_host             = False`n"
    $conf += "db_port             = False`n"
    $conf += "db_name             = False`n"
    $conf += "db_user             = False`n"
    $conf += "db_password         = False`n"
    $conf += "list_db             = False`n"
    $conf += "max_cron_threads    = 0`n"
    $conf += "proxy_mode          = True`n"
    $conf += "without_demo        = all`n"

    if (-not [string]::IsNullOrWhiteSpace($script:Cfg.OdooUrl)) {
        $conf += "odoo_url            = $($script:Cfg.OdooUrl.TrimEnd('/'))`n"
    }
    if (-not [string]::IsNullOrWhiteSpace($script:Cfg.IoTToken)) {
        $conf += "iot_token           = $($script:Cfg.IoTToken)`n"
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($confFile, $conf, $utf8NoBom)
    $script:OI.ConfFile = $confFile
    Write-Log "odoo.conf escrito en modo IoT: $confFile" "OK"

    Update-ServiceConf $confFile
}

function Update-ServiceConf {
    param([string]$ConfFile)

    $regParams = "HKLM:\SYSTEM\CurrentControlSet\Services\$ODOO_SVC_NAME\Parameters"
    $regBase   = "HKLM:\SYSTEM\CurrentControlSet\Services\$ODOO_SVC_NAME"

    if (-not (Test-Path $regParams)) {
        Write-Log "Clave de registro NSSM no encontrada: $regParams" "WARN"
        return
    }

    # Ruta del ejecutable Python y odoo-bin
    $odooBin   = $script:OI.OdooBin
    $pythonDir = "$($script:OI.Dir)\python"

    try {
        $newParams = "`"$odooBin`" --config `"$ConfFile`""
        Set-ItemProperty -Path $regParams -Name "AppParameters" -Value $newParams -Type String -ErrorAction Stop
        Write-Log "AppParameters: $newParams" "OK"
    }
    catch { Write-Log "No se pudo escribir AppParameters: $_" "WARN" }

    # AppDirectory DEBE apuntar al directorio python para que Odoo IoT
    # encuentre el directorio nginx via Path().absolute().parent.glob('*nginx*')
    try {
        Set-ItemProperty -Path $regParams -Name "AppDirectory" -Value $pythonDir -Type String -ErrorAction Stop
        Write-Log "AppDirectory: $pythonDir" "OK"
    }
    catch { Write-Log "No se pudo escribir AppDirectory: $_" "WARN" }

    try {
        Set-ItemProperty -Path $regBase -Name "DependOnService" -Value ([string[]]@()) -Type MultiString -ErrorAction Stop
        Write-Log "DependOnService vaciado." "OK"
    }
    catch { Write-Log "No se pudo limpiar DependOnService: $_" "WARN" }
}

# --------------------------------------------------
# INSTALAR NGINX
# --------------------------------------------------
function Install-Nginx {
    Write-Step "Instalando Nginx WebServer"

    $instDir   = $script:OI.Dir
    $nginxPath = Find-NginxDir $instDir

    if ($nginxPath) {
        Write-Log "Nginx ya presente: $nginxPath" "OK"
        Write-Host "  Nginx ya instalado - verificando configuracion..." -ForegroundColor Green
        Ensure-NginxConfig $nginxPath $instDir
        return
    }

    Write-Host "  Descargando Nginx $NGINX_VERSION ..." -ForegroundColor Yellow
    $nginxZip = "$($script:P.TmpDir)\nginx-1.22.0.zip"
    Invoke-Download $NGINX_URL $nginxZip "Nginx 1.22.0"

    Write-Log "Extrayendo Nginx en $instDir ..."
    try {
        Expand-Archive -Path $nginxZip -DestinationPath $instDir -Force
        Write-Log "Nginx extraido correctamente." "OK"
    }
    catch { Exit-Fatal "Error al extraer Nginx: $_" }

    Start-Sleep -Seconds 2
    $nginxPath = Find-NginxDir $instDir
    if (-not $nginxPath) {
        Exit-Fatal "No se encontro el directorio nginx despues de extraer $nginxZip en $instDir"
    }

    Write-Log "Nginx extraido en: $nginxPath"
    Ensure-NginxConfig $nginxPath $instDir
    Write-Log "Nginx configurado correctamente." "OK"
}

function Ensure-NginxConfig {
    param([string]$NginxPath, [string]$InstDir)

    # Crear directorios requeridos por nginx
    foreach ($sub in @("temp", "logs")) {
        $d = "$NginxPath\$sub"
        if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }

    $confDest = "$NginxPath\conf\nginx.conf"
    $confSrc  = "$InstDir\server\setup\win32\conf\nginx\nginx.conf"

    if (Test-Path $confSrc) {
        Copy-Item $confSrc $confDest -Force
        Write-Log "nginx.conf copiado desde setup." "OK"
    } elseif (-not (Test-Path $confDest)) {
        # Generar nginx.conf minimo si no existe el template
        $nginxConf = @"
events {
    worker_connections  1024;
}

http {
    server {
        listen 443 ssl http2 default_server;
        listen [::]:443 ssl http2 default_server;
        server_name localhost;
        ssl_certificate      nginx-cert.crt;
        ssl_certificate_key  nginx-cert.key;
        ssl_protocols TLSv1 TLSv1.1 TLSv1.2;
        ssl_ciphers HIGH:!aNULL:!MD5;
        location / {
            proxy_read_timeout 600s;
            proxy_pass http://127.0.0.1:8069;
        }
    }
}
"@
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($confDest, $nginxConf, $utf8NoBom)
        Write-Log "nginx.conf generado (template)." "OK"
    }

    # Copiar certificados SSL temporales del posbox
    $certSrc = "$InstDir\server\odoo\addons\point_of_sale\tools\posbox\overwrite_after_init\etc\ssl\certs\nginx-cert.crt"
    $keySrc  = "$InstDir\server\odoo\addons\point_of_sale\tools\posbox\overwrite_after_init\etc\ssl\private\nginx-cert.key"
    $certDst = "$NginxPath\conf\nginx-cert.crt"
    $keyDst  = "$NginxPath\conf\nginx-cert.key"

    if ((Test-Path $certSrc) -and -not (Test-Path $certDst)) {
        Copy-Item $certSrc $certDst -Force
        Write-Log "Certificado SSL temporal copiado." "OK"
    }
    if ((Test-Path $keySrc) -and -not (Test-Path $keyDst)) {
        Copy-Item $keySrc $keyDst -Force
        Write-Log "Clave SSL temporal copiada." "OK"
    }

    if (-not (Test-Path $certDst)) {
        Write-Log "Advertencia: no se encontro nginx-cert.crt. Odoo lo generara al conectar a Odoo.sh." "WARN"
    }
}

# --------------------------------------------------
# INSTALAR GHOSTSCRIPT
# --------------------------------------------------
function Install-Ghostscript {
    Write-Step "Instalando Ghostscript (impresion PDF)"

    $instDir = $script:OI.Dir
    $gsDir   = "$instDir\Ghostscript"

    # Verificar si ya esta instalado (directorio o registro)
    $gsInstalled = (Test-Path "$gsDir\bin\gswin64.exe") -or
                   (Test-Path "$gsDir\bin\gswin64c.exe") -or
                   (Get-ItemProperty "HKLM:\SOFTWARE\Artifex\GPL Ghostscript\*" -ErrorAction SilentlyContinue)

    if ($gsInstalled) {
        Write-Log "Ghostscript ya instalado." "OK"
        Write-Host "  Ghostscript ya instalado - omitiendo." -ForegroundColor Green
        return
    }

    Write-Host "  Descargando Ghostscript 10.01.2 ..." -ForegroundColor Yellow
    $gsInstaller = "$($script:P.TmpDir)\$GS_FILENAME"
    Invoke-Download $GS_URL $gsInstaller "Ghostscript 10.01.2"

    # El instalador de Ghostscript es NSIS: soporta /S y /D=<ruta_sin_espacios>
    # Usamos C:\odoo-iot\gs como ruta auxiliar si instDir tiene espacios
    if ($gsDir -match ' ') {
        $gsDir = "C:\odoo-gs"
        Write-Log "Ruta de instalacion tiene espacios - usando: $gsDir" "WARN"
    }

    Write-Log "Instalando Ghostscript en: $gsDir ..."
    try {
        $p = Start-Process $gsInstaller -ArgumentList "/S /D=$gsDir" -Wait -PassThru
        Write-Log "Ghostscript instalado (codigo: $($p.ExitCode))." "OK"
    }
    catch {
        Write-Log "Error al instalar Ghostscript: $_" "WARN"
        Write-Host "  [!] Ghostscript no pudo instalarse - la impresion de PDF puede no funcionar." -ForegroundColor Yellow
    }
}

# --------------------------------------------------
# DETENER POSTGRESQL (no necesario para IoT)
# --------------------------------------------------
function Stop-PostgreSQLService {
    $pgSvc = Get-Service -Name "postgresql*" -ErrorAction SilentlyContinue |
        Where-Object { $_.Status -eq "Running" } | Select-Object -First 1
    if ($pgSvc) {
        Write-Log "Deteniendo PostgreSQL ($($pgSvc.Name)) - no necesario para IoT..."
        Stop-Service $pgSvc.Name -Force -ErrorAction SilentlyContinue
        Set-Service  $pgSvc.Name -StartupType Manual -ErrorAction SilentlyContinue
        Write-Log "PostgreSQL detenido y configurado en inicio manual." "OK"
    }
}

# --------------------------------------------------
# FIREWALL
# --------------------------------------------------
function Configure-Firewall {
    Write-Step "Reglas de Firewall"
    foreach ($r in @(
        @{ Name = "Odoo IoT interno";     Port = 8069 },
        @{ Name = "Odoo IoT longpolling"; Port = 8072 },
        @{ Name = "Odoo IoT HTTP";        Port = 80   },
        @{ Name = "Odoo IoT HTTPS";       Port = 443  }
    )) {
        if (Get-NetFirewallRule -DisplayName $r.Name -ErrorAction SilentlyContinue) {
            Write-Log "Regla ya existe: $($r.Name)" "OK"; continue
        }
        New-NetFirewallRule `
            -DisplayName $r.Name -Direction Inbound -Action Allow `
            -Protocol TCP -LocalPort $r.Port -Profile "Domain,Private" `
            -ErrorAction SilentlyContinue | Out-Null
        Write-Log "Regla agregada: $($r.Name) (puerto $($r.Port))" "OK"
    }
}

# --------------------------------------------------
# INICIAR Y VERIFICAR SERVICIO IOT
# --------------------------------------------------
function Restart-IoTService {
    $svc = Get-Service $ODOO_SVC_NAME -ErrorAction SilentlyContinue
    if (-not $svc) {
        Write-Log "Servicio $ODOO_SVC_NAME no encontrado." "WARN"
        return
    }

    Write-Log "Reiniciando $ODOO_SVC_NAME ..."
    try {
        Stop-Service  $ODOO_SVC_NAME -Force -ErrorAction SilentlyContinue
        Start-Sleep   -Seconds 3
        Set-Service   $ODOO_SVC_NAME -StartupType Automatic -ErrorAction SilentlyContinue
        Start-Service $ODOO_SVC_NAME -ErrorAction Stop
        Start-Sleep   -Seconds 3
        $svcCheck = Get-Service $ODOO_SVC_NAME -ErrorAction SilentlyContinue
        if ($svcCheck -and $svcCheck.Status -eq "Running") {
            Write-Log "Servicio corriendo correctamente." "OK"
        } else {
            Write-Log "Servicio inicio pero estado: $($svcCheck.Status)" "WARN"
        }
    }
    catch { Write-Log "Error al iniciar servicio: $_" "WARN" }
}

function Wait-IoTReady {
    Write-Step "Esperando que el IoT Box este listo"
    Write-Host "  Esperando que Odoo inicie (maximo 3 minutos)..." -ForegroundColor DarkGray
    Write-Host ""

    $maxWait  = 36
    $attempt  = 0
    $iotReady = $false

    while ($attempt -lt $maxWait) {
        $attempt++
        try {
            $r = Invoke-WebRequest -Uri "http://localhost:8069" -UseBasicParsing -TimeoutSec 5 -ErrorAction Stop
            if ($r.StatusCode -eq 200) {
                $iotReady = $true
                Write-Host ""
                Write-Log "IoT Box listo en http://localhost:8069 (intento $attempt)" "OK"
                break
            }
        }
        catch {}

        $bar  = "#" * [math]::Floor($attempt * 30 / $maxWait)
        $rest = " " * (30 - $bar.Length)
        Write-Host "`r  [$bar$rest] $($attempt * 5)s" -NoNewline -ForegroundColor DarkGray
        Start-Sleep -Seconds 5
    }
    Write-Host ""

    if (-not $iotReady) {
        Write-Log "El IoT Box no respondio en 3 minutos." "WARN"
        Write-Host ""
        Write-Host "  +---------------------------------------------------------+" -ForegroundColor Red
        Write-Host "  |  ADVERTENCIA: http://localhost:8069 no responde aun     |" -ForegroundColor Red
        Write-Host "  +---------------------------------------------------------+" -ForegroundColor Red
        Write-Host ""

        $svcNow = Get-Service $ODOO_SVC_NAME -ErrorAction SilentlyContinue
        if ($svcNow) {
            $svcColor = if ($svcNow.Status -eq "Running") { "Green" } else { "Red" }
            Write-Host "  Servicio $ODOO_SVC_NAME : $($svcNow.Status)" -ForegroundColor $svcColor
        }

        $portCheck = netstat.exe -ano 2>$null | Where-Object { $_ -match ':8069\s' }
        if ($portCheck) {
            Write-Host "  Puerto 8069: EN USO (Odoo iniciando o ya inicio)" -ForegroundColor Yellow
        } else {
            Write-Host "  Puerto 8069: NO ESCUCHANDO" -ForegroundColor Red
        }

        $logIot = "$($script:P.LogDir)\odoo-iot.log"
        if (Test-Path $logIot) {
            $tail = Get-Content $logIot -Tail 25 -ErrorAction SilentlyContinue
            if ($tail) {
                Write-Host ""
                Write-Host "  --- Ultimas 25 lineas del log de Odoo ---" -ForegroundColor Yellow
                $tail | ForEach-Object {
                    $color = if ($_ -match 'ERROR|CRITICAL|error') { "Red" } elseif ($_ -match 'WARNING|WARN') { "Yellow" } else { "DarkGray" }
                    Write-Host "  $_" -ForegroundColor $color
                }
                Write-Host "  --- Fin del log ---" -ForegroundColor Yellow
            }
        }
        Write-Host ""
    }

    return $iotReady
}

# --------------------------------------------------
# MOSTRAR INFORMACION DEL IOT BOX
# --------------------------------------------------
function Show-IoTInfo {
    Write-Host ""
    Write-Host "  Recopilando informacion del IoT Box..." -ForegroundColor DarkGray

    $localIPs = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.InterfaceAlias -notmatch "Loopback|Virtual|Hyper|vEthernet" -and
                       $_.IPAddress -notmatch "^127\."    -and
                       $_.IPAddress -notmatch "^169\.254\." -and
                       $_.IPAddress -ne "0.0.0.0" } |
        Select-Object -ExpandProperty IPAddress)
    if (-not $localIPs) { $localIPs = @("127.0.0.1") }

    $iotData     = $null
    $pairingCode = $null
    $iotHostname = $null
    $iotMAC      = $null
    $iotVersion  = $null
    $iotDevices  = @()
    $serverStatus= $null
    $nginxStatus = $null

    try {
        $r = Invoke-WebRequest -Uri "http://localhost:8069/hw_posbox_homepage/data" -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop
        $iotData = $r.Content | ConvertFrom-Json -ErrorAction SilentlyContinue
        if ($iotData) {
            if ($iotData.PSObject.Properties['pairing_code'])  { $pairingCode  = $iotData.pairing_code }
            if ($iotData.PSObject.Properties['hostname'])      { $iotHostname  = $iotData.hostname }
            if ($iotData.PSObject.Properties['mac'])           { $iotMAC       = $iotData.mac }
            if ($iotData.PSObject.Properties['version'])       { $iotVersion   = "$($iotData.version) ($($iotData.system))" }
            if ($iotData.PSObject.Properties['server_status']) { $serverStatus = $iotData.server_status }
            if ($iotData.PSObject.Properties['ip'] -and $iotData.ip) { $localIPs = @($iotData.ip) }
            if ($iotData.PSObject.Properties['iot_device_status'] -and $iotData.iot_device_status) {
                $iotDevices = @($iotData.iot_device_status)
            }
        }
    }
    catch {}

    # Verificar nginx
    $nginxDir = Find-NginxDir $script:OI.Dir
    if ($nginxDir) {
        $nginxExe = "$nginxDir\nginx.exe"
        $nginxStatus = if (Test-Path $nginxExe) { "OK ($nginxDir)" } else { "Directorio presente, exe no encontrado" }
    } else {
        $nginxStatus = "NO INSTALADO"
    }

    # Verificar Ghostscript
    $gsStatus = if (
        (Test-Path "$($script:OI.Dir)\Ghostscript\bin\gswin64.exe") -or
        (Test-Path "$($script:OI.Dir)\Ghostscript\bin\gswin64c.exe") -or
        (Test-Path "C:\odoo-gs\bin\gswin64c.exe") -or
        (Get-ItemProperty "HKLM:\SOFTWARE\Artifex\GPL Ghostscript\*" -ErrorAction SilentlyContinue)
    ) { "OK" } else { "NO INSTALADO" }

    $svcFinal   = Get-Service $ODOO_SVC_NAME -ErrorAction SilentlyContinue
    $portListen = netstat.exe -ano 2>$null | Where-Object { $_ -match ':8069\s+.*LISTEN' }
    $portStatus = if ($portListen) { "Escuchando" } else { "NO escuchando" }

    $sep = "=" * 58
    Write-Host ""
    Write-Host "  $sep" -ForegroundColor Green
    Write-Host "  ODOO 17.0 IOT BOX - ACTIVO" -ForegroundColor Green
    Write-Host "  $sep" -ForegroundColor Green
    Write-Host ""

    $sColor = if ($svcFinal -and $svcFinal.Status -eq "Running") { "Green" } else { "Red" }
    $sLabel = if ($svcFinal) { "$($svcFinal.Status)" } else { "NO ENCONTRADO" }
    Write-Host "  Servicio : $sLabel  |  Puerto 8069: $portStatus" -ForegroundColor $sColor
    Write-Host ""

    Write-Host "  COMPONENTES:" -ForegroundColor Yellow
    $nginxColor = if ($nginxStatus -like "OK*") { "Green" } else { "Red" }
    $gsColor    = if ($gsStatus -eq "OK") { "Green" } else { "Yellow" }
    Write-Host "    Nginx      : $nginxStatus" -ForegroundColor $nginxColor
    Write-Host "    Ghostscript: $gsStatus" -ForegroundColor $gsColor
    Write-Host ""

    Write-Host "  ACCESO:" -ForegroundColor Yellow
    foreach ($ip in $localIPs) {
        Write-Host "    http://${ip}:8069" -ForegroundColor Cyan
        Write-Host "    https://${ip} (via Nginx)" -ForegroundColor Cyan
    }
    Write-Host "    http://localhost:8069" -ForegroundColor Cyan
    Write-Host ""

    Write-Host "  DATOS:" -ForegroundColor Yellow
    if ($iotHostname) { Write-Host "    Hostname     : $iotHostname" -ForegroundColor White }
    if ($localIPs)    { Write-Host "    IP           : $($localIPs[0])" -ForegroundColor White }
    if ($iotMAC)      { Write-Host "    MAC          : $iotMAC" -ForegroundColor White }
    if ($iotVersion)  { Write-Host "    Version      : $iotVersion" -ForegroundColor White }
    if ($pairingCode) {
        Write-Host "    Pairing Code : $pairingCode" -ForegroundColor Cyan
    } else {
        Write-Host "    Pairing Code : ver http://localhost:8069 en el navegador" -ForegroundColor Yellow
    }
    $srvColor = if ($serverStatus -eq "Not Configured") { "Yellow" } else { "Green" }
    if ($serverStatus) { Write-Host "    Estado server: $serverStatus" -ForegroundColor $srvColor }
    Write-Host ""

    if ($iotDevices.Count -gt 0) {
        Write-Host "  DISPOSITIVOS DETECTADOS:" -ForegroundColor Yellow
        $iotDevices | ForEach-Object {
            if ($_.PSObject.Properties['type'] -and $_.PSObject.Properties['name']) {
                Write-Host "    [$($_.type)] $($_.name)" -ForegroundColor White
            }
        }
        Write-Host ""
    }

    Write-Host "  PARA CONECTAR A ODOO.SH:" -ForegroundColor Yellow
    Write-Host "    1. Odoo.sh > modulo IoT > IoT Boxes > Conectar" -ForegroundColor White
    if ($pairingCode) {
        Write-Host "    2. Ingresar Pairing Code: $pairingCode" -ForegroundColor Cyan
    } else {
        Write-Host "    2. Abrir http://$($localIPs[0]):8069 y obtener el Pairing Code" -ForegroundColor White
    }
    Write-Host ""
    Write-Host "  $sep" -ForegroundColor Green

    Write-Log "IoT Box activo. IP: $($localIPs[0]):8069  PairingCode: $pairingCode  Nginx: $nginxStatus  GS: $gsStatus"
    Write-Host ""
    Write-Host "  Presione Enter para salir..." -ForegroundColor Gray
    try { $null = Read-Host } catch {}
}

# --------------------------------------------------
# BANNER
# --------------------------------------------------
function Show-Banner {
    Write-Host ""
    Write-Host "  ============================================================" -ForegroundColor Cyan
    Write-Host "   Odoo 17.0 IoT Box  -  Instalador Automatico para Windows" -ForegroundColor Cyan
    Write-Host "   Incluye: Odoo Server + Nginx + Ghostscript" -ForegroundColor Cyan
    Write-Host "  ============================================================" -ForegroundColor Cyan
    Write-Host ""
}

# --------------------------------------------------
# MAIN
# --------------------------------------------------
function Main {
    Show-Banner

    # 1. Cargar config.json
    $jsonPath = ""
    if ($ConfigFile -and (Test-Path $ConfigFile)) {
        $jsonPath = $ConfigFile
    } else {
        $scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { $PWD.Path }
        $candidate = Join-Path $scriptDir "config.json"
        if (Test-Path $candidate) { $jsonPath = $candidate }
    }
    if ($jsonPath) { $null = Import-JsonConfig -FilePath $jsonPath }

    Initialize-WorkPaths

    # 2. Verificar instalacion existente
    $mode = Invoke-ExistingCheck

    # 3. Ya instalado: asegurar que todo este correcto y corriendo
    if ($mode -eq "running") {
        foreach ($d in @($script:P.WorkDir, $script:P.LogDir, $script:P.DataDir)) {
            if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        }
        if (-not (Test-Path $script:P.LogFile)) {
            New-Item -ItemType File -Path $script:P.LogFile -Force | Out-Null
        }
        $script:OI = Find-OdooInstall
        Write-IoTConf
        Install-Nginx
        Install-Ghostscript
        Stop-PostgreSQLService
        Configure-Firewall
        Restart-IoTService
        Wait-IoTReady | Out-Null
        Show-IoTInfo
        return
    }

    # 4. Resumen
    if (-not (Show-Summary)) {
        Write-Host "`n  Instalacion cancelada." -ForegroundColor Yellow
        exit 0
    }

    Write-Log "===== INICIO INSTALACION ODOO 17.0 IOT BOX ====="
    Write-Log "InstallDir: $($script:Cfg.InstallDir)"

    # 5. Verificaciones previas
    Invoke-PreflightChecks

    # 6. Crear directorios de trabajo
    Initialize-WorkDirectories

    # 7. Instalar Odoo en silencio
    $script:OI = Install-OdooOfficial

    # 8. Escribir odoo.conf completo para modo IoT
    Write-IoTConf

    # 9. Instalar Nginx (obligatorio para IoT en Windows)
    Install-Nginx

    # 10. Instalar Ghostscript (obligatorio para impresion PDF)
    Install-Ghostscript

    # 11. Detener PostgreSQL (no necesario para IoT)
    Stop-PostgreSQLService

    # 12. Firewall
    Configure-Firewall

    # 13. Reiniciar servicio Odoo IoT
    Write-Step "Iniciando servicio Odoo IoT"
    Restart-IoTService

    # 14. Esperar a que el IoT Box este listo
    Wait-IoTReady | Out-Null

    # 15. Mostrar informacion del IoT Box
    Show-IoTInfo
}

try {
    Main
} catch {
    Write-Host ""
    Write-Host "  !! ERROR NO CAPTURADO: $_" -ForegroundColor Red
    Write-Host "  En: $($_.InvocationInfo.PositionMessage)" -ForegroundColor DarkRed
    Write-Host ""
    Write-Host "  Presione Enter para salir..." -ForegroundColor Gray
    try { $null = Read-Host } catch {}
    exit 1
}
