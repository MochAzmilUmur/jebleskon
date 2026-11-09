#Requires -Version 5.1
<#
.SYNOPSIS
    Jebleskon installer for Windows.

.DESCRIPTION
    Installs Jebleskon: builds the binary, copies it to C:\Tools\jebleskon\,
    adds it to the user PATH, and registers the Windows Explorer context menu.
    Must be run as Administrator.

.PARAMETER Uninstall
    Remove Jebleskon, its context menu entries, and its PATH entry.

.EXAMPLE
    # Install
    Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
    .\install.ps1

.EXAMPLE
    # Uninstall
    .\install.ps1 -Uninstall
#>
param(
    [switch]$Uninstall
)

$ErrorActionPreference = 'Continue'   # do NOT use Stop — let each step handle its own errors

# ── Colour helpers ────────────────────────────────────────────────────────────
function Write-Info  { param($msg) Write-Host "[INFO]  $msg" -ForegroundColor Cyan }
function Write-Ok    { param($msg) Write-Host "[OK]    $msg" -ForegroundColor Green }
function Write-Warn  { param($msg) Write-Host "[WARN]  $msg" -ForegroundColor Yellow }
function Write-Fail  { param($msg) Write-Host "[ERROR] $msg" -ForegroundColor Red }

# ── Constants ─────────────────────────────────────────────────────────────────
$ScriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Definition
$InstallDir = 'C:\Tools\jebleskon'
$ExePath    = "$InstallDir\jebleskon.exe"

# ── Require Administrator ─────────────────────────────────────────────────────
function Assert-IsAdmin {
    $id  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pri = [Security.Principal.WindowsPrincipal]$id
    if (-not $pri.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Fail "Jalankan PowerShell sebagai Administrator (klik kanan -> Run as administrator)."
        exit 1
    }
}

# ── Refresh PATH in current session ──────────────────────────────────────────
function Update-SessionPath {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user    = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = "$machine;$user"
}

# ── Check / install Go ────────────────────────────────────────────────────────
function Install-Go {
    $goExe = Get-Command go -ErrorAction SilentlyContinue
    if ($goExe) {
        $raw  = & go version 2>&1
        if ($raw -match 'go(\d+)\.(\d+)') {
            $maj = [int]$Matches[1]; $min = [int]$Matches[2]
            if ($maj -gt 1 -or ($maj -eq 1 -and $min -ge 22)) {
                Write-Ok "Go $maj.$min sudah terpasang."
                return
            }
            Write-Warn "Go $maj.$min ditemukan, butuh >= 1.22."
        }
    } else {
        Write-Info "Go tidak ditemukan."
    }

    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if ($winget) {
        Write-Info "Memasang Go via winget..."
        $result = & winget install --id GoLang.Go --silent `
            --accept-package-agreements --accept-source-agreements 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-Warn "winget install Go gagal (exit $LASTEXITCODE). Output:"
            Write-Warn $result
            Write-Warn "Unduh dan pasang Go 1.22+ dari: https://go.dev/dl/"
            Write-Warn "Setelah selesai, jalankan ulang skrip ini."
            exit 1
        }
        Update-SessionPath
        Write-Ok "Go terpasang."
    } else {
        Write-Warn "winget tidak tersedia."
        Write-Warn "Unduh dan pasang Go 1.22+ dari: https://go.dev/dl/"
        Write-Warn "Setelah selesai, jalankan ulang skrip ini."
        exit 1
    }
}

# ── Check optional deps ───────────────────────────────────────────────────────
function Test-OptionalDeps {
    Write-Host ""
    Write-Info "Memeriksa dependensi opsional..."

    $gsOk = [bool](Get-Command gs      -ErrorAction SilentlyContinue)
    $soOk = [bool](Get-Command soffice -ErrorAction SilentlyContinue)

    if ($gsOk)  { Write-Ok   "Ghostscript (gs) ditemukan." }
    else        { Write-Warn "Ghostscript tidak ditemukan — aksi 'Compress PDF' tidak akan berfungsi." }

    if ($soOk)  { Write-Ok   "LibreOffice (soffice) ditemukan." }
    else        { Write-Warn "LibreOffice tidak ditemukan — aksi 'Convert to PDF/DOCX' tidak akan berfungsi." }

    if (-not $gsOk -or -not $soOk) {
        Write-Host ""
        Write-Host "  Ghostscript : https://www.ghostscript.com/releases/gsdnld.html" -ForegroundColor Yellow
        Write-Host "  LibreOffice : https://www.libreoffice.org/download/libreoffice-fresh/" -ForegroundColor Yellow
        Write-Host "  Setelah memasang, pastikan folder bin-nya ada di PATH." -ForegroundColor Yellow
    }
}

# ── Build binary ──────────────────────────────────────────────────────────────
function Build-JebleskonBinary {
    Write-Info "Mengunduh modul Go..."
    Push-Location $ScriptDir
    try {
        & go mod download 2>&1 | ForEach-Object { Write-Host "  $_" }
        if ($LASTEXITCODE -ne 0) {
            Write-Fail "go mod download gagal."
            exit 1
        }

        Write-Info "Membangun jebleskon.exe..."
        & go build -trimpath -ldflags "-s -w" -o "$ScriptDir\jebleskon.exe" .\cmd\jebleskon 2>&1 |
            ForEach-Object { Write-Host "  $_" }
        if ($LASTEXITCODE -ne 0) {
            Write-Fail "go build gagal. Pastikan Go >= 1.22 terpasang."
            exit 1
        }
        Write-Ok "Binary berhasil dibangun."
    } finally {
        Pop-Location
    }
}

# ── Install binary ────────────────────────────────────────────────────────────
function Install-JebleskonBinary {
    if (-not (Test-Path $InstallDir)) {
        New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
    }
    Copy-Item "$ScriptDir\jebleskon.exe" $ExePath -Force
    Write-Ok "Binary dipasang di $ExePath"

    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if (-not $userPath) { $userPath = '' }
    if ($userPath -notlike "*$InstallDir*") {
        [Environment]::SetEnvironmentVariable('Path', "$userPath;$InstallDir", 'User')
        $env:Path += ";$InstallDir"
        Write-Ok "PATH diperbarui: $InstallDir"
    } else {
        Write-Info "PATH sudah mengandung $InstallDir"
    }
}

# ── Registry helper ───────────────────────────────────────────────────────────
function Set-RegEntry {
    param(
        [string]$KeyPath,
        [string]$Name,
        [string]$Value
    )
    $fullPath = "Registry::$KeyPath"
    if (-not (Test-Path $fullPath)) {
        New-Item -Path $fullPath -Force | Out-Null
    }
    if ($Name -eq '(Default)') {
        Set-Item -Path $fullPath -Value $Value -Force
    } else {
        Set-ItemProperty -Path $fullPath -Name $Name -Value $Value -Force
    }
}

# ── Register context menu ─────────────────────────────────────────────────────
function Register-ContextMenu {
    Write-Info "Mendaftarkan menu konteks Windows Explorer..."

    # All-files cascade root
    $r = 'HKEY_CLASSES_ROOT\*\shell\Jebleskon'
    Set-RegEntry $r 'MUIVerb' 'Jebleskon'
    Set-RegEntry $r 'SubCommands' ''
    Set-RegEntry $r 'Icon' 'shell32.dll,71'

    # Compress
    Set-RegEntry "$r\shell\01compress" 'MUIVerb' 'Compress PDF'
    Set-RegEntry "$r\shell\01compress" 'Icon' $ExePath
    Set-RegEntry "$r\shell\01compress\command" '(Default)' "`"$ExePath`" --action compress --files `"%1`""

    # Split
    Set-RegEntry "$r\shell\02split" 'MUIVerb' 'Split PDF into pages'
    Set-RegEntry "$r\shell\02split" 'Icon' $ExePath
    Set-RegEntry "$r\shell\02split\command" '(Default)' "`"$ExePath`" --action split --files `"%1`""

    # Convert
    Set-RegEntry "$r\shell\03convert" 'MUIVerb' 'Convert to PDF / DOCX'
    Set-RegEntry "$r\shell\03convert" 'Icon' $ExePath
    Set-RegEntry "$r\shell\03convert\command" '(Default)' "`"$ExePath`" --action convert-doc --files `"%1`""

    # PDF-specific submenu
    $p = 'HKEY_CLASSES_ROOT\SystemFileAssociations\.pdf\shell\Jebleskon'
    Set-RegEntry $p 'MUIVerb' 'Jebleskon'
    Set-RegEntry $p 'SubCommands' ''
    Set-RegEntry $p 'Icon' 'shell32.dll,71'

    Set-RegEntry "$p\shell\01compress" 'MUIVerb' 'Compress PDF'
    Set-RegEntry "$p\shell\01compress\command" '(Default)' "`"$ExePath`" --action compress --files `"%1`""

    Set-RegEntry "$p\shell\02split" 'MUIVerb' 'Split PDF into pages'
    Set-RegEntry "$p\shell\02split\command" '(Default)' "`"$ExePath`" --action split --files `"%1`""

    Set-RegEntry "$p\shell\03convert" 'MUIVerb' 'Convert to PDF / DOCX'
    Set-RegEntry "$p\shell\03convert\command" '(Default)' "`"$ExePath`" --action convert-doc --files `"%1`""

    Write-Ok "Menu konteks terdaftar."
}

# ── Uninstall ─────────────────────────────────────────────────────────────────
function Remove-Jebleskon {
    Write-Info "Menghapus Jebleskon..."

    $keys = @(
        'HKEY_CLASSES_ROOT\*\shell\Jebleskon',
        'HKEY_CLASSES_ROOT\SystemFileAssociations\.pdf\shell\Jebleskon'
    )
    foreach ($k in $keys) {
        $full = "Registry::$k"
        if (Test-Path $full) {
            Remove-Item -Path $full -Recurse -Force
            Write-Ok "Registry key dihapus: $k"
        }
    }

    if (Test-Path $InstallDir) {
        Remove-Item $InstallDir -Recurse -Force
        Write-Ok "Folder dihapus: $InstallDir"
    }

    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ($userPath) {
        $newPath = ($userPath -split ';' | Where-Object { $_.Trim() -ne $InstallDir }) -join ';'
        [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
        Write-Ok "PATH dibersihkan."
    }

    Write-Ok "Jebleskon berhasil dihapus."
    exit 0
}

# ── Entry point ───────────────────────────────────────────────────────────────
Write-Host ""
Write-Host "╔══════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║        Jebleskon Installer           ║" -ForegroundColor Cyan
Write-Host "╚══════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

Assert-IsAdmin

if ($Uninstall) {
    Remove-Jebleskon
}

Install-Go
Test-OptionalDeps
Build-JebleskonBinary
Install-JebleskonBinary
Register-ContextMenu

Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════╗" -ForegroundColor Green
Write-Host "║  Instalasi selesai!                                  ║" -ForegroundColor Green
Write-Host "║  Klik kanan file PDF/dokumen di Explorer untuk       ║" -ForegroundColor Green
Write-Host "║  melihat menu Jebleskon.                             ║" -ForegroundColor Green
Write-Host "╚══════════════════════════════════════════════════════╝" -ForegroundColor Green
Write-Host ""
Write-Warn "Buka ulang File Explorer agar menu konteks muncul."
Write-Warn "Untuk menghapus: .\install.ps1 -Uninstall"
