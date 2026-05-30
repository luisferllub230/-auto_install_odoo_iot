#Requires -Version 5.1
<#
.SYNOPSIS
    Compila install-odoo-iot.ps1 en un ejecutable .exe standalone.

.DESCRIPTION
    Usa PS2EXE (PowerShell Gallery) para empaquetar el instalador en un .exe
    que puede ejecutarse con doble clic sin necesitar PowerShell abierto.
    El .exe solicita permisos de administrador automaticamente (UAC).

.NOTES
    Requiere acceso a internet para instalar PS2EXE la primera vez.
    Ejecutar como Administrador (o al menos como usuario con permisos de instalacion).
#>

$ErrorActionPreference = "Stop"
$scriptDir = $PSScriptRoot

Write-Host ""
Write-Host "  Compilador de OdooIoT-Installer.exe" -ForegroundColor Cyan
Write-Host "  =====================================" -ForegroundColor Cyan
Write-Host ""

# Verificar que el script fuente existe
$inputFile  = Join-Path $scriptDir "install-odoo-iot.ps1"
$outputFile = Join-Path $scriptDir "OdooIoT-Installer.exe"

if (-not (Test-Path $inputFile)) {
    Write-Host "  [ERROR] No se encontro install-odoo-iot.ps1 en $scriptDir" -ForegroundColor Red
    exit 1
}

# Instalar PS2EXE si no esta disponible
$ps2exe = Get-Module -ListAvailable -Name ps2exe -ErrorAction SilentlyContinue
if (-not $ps2exe) {
    Write-Host "  Instalando PS2EXE desde PowerShell Gallery ..." -ForegroundColor Yellow
    try {
        # Asegurar TLS 1.2 para la descarga
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
        Install-Module -Name ps2exe -Force -Scope CurrentUser -Repository PSGallery
        Write-Host "  PS2EXE instalado." -ForegroundColor Green
    }
    catch {
        Write-Host "  [ERROR] No se pudo instalar PS2EXE: $_" -ForegroundColor Red
        Write-Host "  Instale manualmente: Install-Module -Name ps2exe -Force -Scope CurrentUser" -ForegroundColor Yellow
        exit 1
    }
}

Import-Module ps2exe -Force

Write-Host "  Compilando $inputFile ..." -ForegroundColor Yellow
Write-Host "  Destino: $outputFile" -ForegroundColor Gray
Write-Host ""

try {
    Invoke-PS2EXE `
        -InputFile   $inputFile `
        -OutputFile  $outputFile `
        -RequireAdmin `
        -Title       "Odoo IoT Box Installer" `
        -Description "Instalador interactivo del IoT Box de Odoo para Windows" `
        -Company     "Progressa Group" `
        -Version     "2.0.0.0" `
        -x64 `
        -NoConsole:$false

    if (Test-Path $outputFile) {
        $sizeMB = [math]::Round((Get-Item $outputFile).Length / 1MB, 1)
        Write-Host ""
        Write-Host "  EXE generado exitosamente:" -ForegroundColor Green
        Write-Host "  $outputFile ($sizeMB MB)" -ForegroundColor Cyan
        Write-Host ""
        Write-Host "  Para distribuir:" -ForegroundColor Yellow
        Write-Host "  - Copie OdooIoT-Installer.exe al equipo destino"
        Write-Host "  - Opcionalmente copie config.json en la misma carpeta para pre-configurar"
        Write-Host "  - El usuario hace doble clic y acepta el UAC de administrador"
        Write-Host ""
    } else {
        Write-Host "  [ERROR] No se encontro el archivo de salida." -ForegroundColor Red
        exit 1
    }
}
catch {
    Write-Host "  [ERROR] Fallo la compilacion: $_" -ForegroundColor Red
    exit 1
}
