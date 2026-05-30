#Requires -Version 5.1
# Ejecutar como Administrador

$ErrorActionPreference = "SilentlyContinue"
$ProgressPreference    = "SilentlyContinue"

Write-Host ""
Write-Host "  ============================================================" -ForegroundColor Cyan
Write-Host "   Desinstalador Odoo 17.0 IoT Box" -ForegroundColor Cyan
Write-Host "  ============================================================" -ForegroundColor Cyan
Write-Host ""

# 1. Detener servicios
foreach ($svc in @("odoo-server-17.0", "odoo-server-17.0-nginx")) {
    if (Get-Service $svc -ErrorAction SilentlyContinue) {
        Write-Host "  Deteniendo $svc ..." -ForegroundColor Yellow
        Stop-Service $svc -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 3
    }
}

# 2. Encontrar directorio de instalacion
$installDir = $null
foreach ($rp in @(
    "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
    "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
)) {
    $key = Get-ItemProperty $rp -ErrorAction SilentlyContinue |
        Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -match "^Odoo 17" } |
        Select-Object -First 1
    if ($key -and $key.InstallLocation) { $installDir = $key.InstallLocation.TrimEnd('\'); break }
}
if (-not $installDir) {
    foreach ($d in @("C:\odoo", "C:\Odoo")) {
        if (Test-Path "$d\python\python.exe") { $installDir = $d; break }
    }
}
if (-not $installDir) {
    $pf = Get-ChildItem "C:\Program Files" -Filter "Odoo 17*" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($pf) { $installDir = $pf.FullName }
}

# 3. Eliminar servicios via NSSM
if ($installDir) {
    $nssm = "$installDir\nssm\win64\nssm.exe"
    if (Test-Path $nssm) {
        foreach ($svc in @("odoo-server-17.0", "odoo-server-17.0-nginx")) {
            Write-Host "  Eliminando servicio $svc via NSSM ..." -ForegroundColor Yellow
            & $nssm remove $svc confirm 2>&1 | Out-Null
        }
    }
}
# Fallback: sc delete
foreach ($svc in @("odoo-server-17.0", "odoo-server-17.0-nginx")) {
    sc.exe delete $svc 2>&1 | Out-Null
}

# 4. Ejecutar desinstalador oficial de Odoo
if ($installDir -and (Test-Path "$installDir\Uninstall.exe")) {
    Write-Host "  Ejecutando desinstalador oficial de Odoo ..." -ForegroundColor Yellow
    $p = Start-Process "$installDir\Uninstall.exe" -ArgumentList "/S" -Wait -PassThru
    Write-Host "  Desinstalador termino (codigo: $($p.ExitCode))" -ForegroundColor Gray
    Start-Sleep -Seconds 5
}

# 5. Eliminar directorio de instalacion (por si quedan restos)
if ($installDir -and (Test-Path $installDir)) {
    Write-Host "  Eliminando directorio: $installDir ..." -ForegroundColor Yellow
    Remove-Item $installDir -Recurse -Force -ErrorAction SilentlyContinue
}

# 6. Eliminar Ghostscript si fue instalado por el script
foreach ($gsPath in @("C:\odoo-gs", "C:\odoo\Ghostscript")) {
    if (Test-Path "$gsPath\bin\uninstgs.exe") {
        Write-Host "  Desinstalando Ghostscript desde $gsPath ..." -ForegroundColor Yellow
        Start-Process "$gsPath\bin\uninstgs.exe" -ArgumentList "/S" -Wait -ErrorAction SilentlyContinue
    }
    if (Test-Path $gsPath) {
        Remove-Item $gsPath -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 7. Eliminar directorio de trabajo
foreach ($d in @("C:\odoo-iot")) {
    if (Test-Path $d) {
        Write-Host "  Eliminando directorio de trabajo: $d ..." -ForegroundColor Yellow
        Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 8. Limpiar reglas de firewall
Write-Host "  Eliminando reglas de firewall ..." -ForegroundColor Yellow
foreach ($rule in @("Odoo IoT HTTP","Odoo IoT HTTPS","Odoo IoT interno","Odoo IoT longpolling")) {
    Remove-NetFirewallRule -DisplayName $rule -ErrorAction SilentlyContinue
}

# 9. Limpiar registro
foreach ($key in @(
    "HKLM:\SOFTWARE\Odoo 17.0",
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Odoo 17.0"
)) {
    if (Test-Path $key) {
        Remove-Item $key -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 10. Verificacion final
Write-Host ""
Write-Host "  --- Verificacion final ---" -ForegroundColor Cyan

$svcLeft = Get-Service "odoo-server-17.0" -ErrorAction SilentlyContinue
if ($svcLeft) {
    Write-Host "  [!] Servicio aun presente: $($svcLeft.Status)" -ForegroundColor Red
} else {
    Write-Host "  [OK] Servicio eliminado." -ForegroundColor Green
}

if ($installDir -and (Test-Path $installDir)) {
    Write-Host "  [!] Directorio aun presente: $installDir" -ForegroundColor Yellow
    Write-Host "       (puede requerir reinicio para liberar archivos en uso)" -ForegroundColor DarkGray
} else {
    Write-Host "  [OK] Directorio de instalacion eliminado." -ForegroundColor Green
}

if (Test-Path "C:\odoo-iot") {
    Write-Host "  [!] Directorio de trabajo aun presente: C:\odoo-iot" -ForegroundColor Yellow
} else {
    Write-Host "  [OK] Directorio de trabajo eliminado." -ForegroundColor Green
}

Write-Host ""
Write-Host "  Desinstalacion completa. Puede ejecutar el nuevo instalador." -ForegroundColor Green
Write-Host ""
Write-Host "  Presione Enter para salir..." -ForegroundColor Gray
try { $null = Read-Host } catch {}
