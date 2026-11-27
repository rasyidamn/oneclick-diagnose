<#
.SYNOPSIS
    Memasang ITDiag ke C:\Program Files\ITDiag + shortcut "Diagnosa PC" di desktop semua user.

.DESCRIPTION
    HARUS dijalankan sebagai admin (atau sebagai SYSTEM lewat GPO startup script).

    Kenapa Program Files? Hanya admin yang bisa mengubah file di sana. Ini penting
    karena perbaikan admin (UAC) dan "Run as administrator" menjalankan script
    ITDiag dengan hak admin; jika user biasa bisa mengubah script-nya, kode sisipan
    ikut berjalan sebagai admin. ITDiag sendiri menolak fitur admin jika lokasinya
    tidak aman (Test-DiagInstallSecure).

    Langkah:
      1. Salin file aplikasi ke folder tujuan (isi lama dihapus dulu).
      2. Normalkan izin: pemilik = Administrators, lalu ACL di-reset agar mewarisi
         Program Files. (Tanpa ini, entri "CREATOR OWNER" berubah menjadi izin penuh
         untuk akun admin yang menyalin, dan pemeriksaan keamanan menganggapnya tidak aman.)
      3. Verifikasi dengan Test-DiagInstallSecure.
      4. Buat shortcut "Diagnosa PC" di Public Desktop.

    Lewat GPO (dijalankan sebagai SYSTEM setiap PC menyala):
      Computer Configuration > Policies > Windows Settings > Scripts > Startup
      Program : powershell.exe
      Param   : -NoProfile -ExecutionPolicy Bypass -File "\\server\share\ITDiag\tools\Install-ITDiag.ps1"
    Folder sumber di share juga HARUS read-only untuk user biasa.

.PARAMETER Destination
    Folder tujuan. Wajib berada di dalam Program Files. Default: C:\Program Files\ITDiag

.PARAMETER Uninstall
    Hapus folder tujuan dan shortcut.

.PARAMETER NoShortcut
    Jangan membuat shortcut di desktop.

.EXAMPLE
    # Dari PowerShell yang dijalankan "Run as administrator", di folder proyek:
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\Install-ITDiag.ps1

.NOTES
    Exit code: 0 = berhasil, 1 = bukan admin, 2 = verifikasi keamanan gagal, 3 = error lain.
#>
[CmdletBinding()]
param(
    [string]$Destination,
    [switch]$Uninstall,
    [switch]$NoShortcut
)

$ErrorActionPreference = 'Stop'
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$source   = Split-Path -Parent $toolsDir
if (-not $Destination) { $Destination = Join-Path $env:ProgramFiles 'ITDiag' }
$Destination = [System.IO.Path]::GetFullPath($Destination).TrimEnd('\')
$shortcut = Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'Diagnosa PC.lnk'

function Write-Step([string]$Text) { Write-Host "  - $Text" }

try {
    # --- Pengaman 1: harus admin ---------------------------------------------
    $principal = New-Object System.Security.Principal.WindowsPrincipal([System.Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Host '  Installer ini harus dijalankan sebagai admin (Run as administrator).' -ForegroundColor Red
        exit 1
    }

    # --- Pengaman 2: tujuan wajib di dalam Program Files ----------------------
    # Mencegah -Uninstall atau salah ketik menghapus folder lain.
    $programFiles = [System.IO.Path]::GetFullPath($env:ProgramFiles).TrimEnd('\')
    if (-not $Destination.StartsWith($programFiles + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Tujuan harus berada di dalam $programFiles (diberikan: $Destination)."
    }

    Write-Host ''
    if ($Uninstall) {
        Write-Host "  Menghapus ITDiag dari $Destination" -ForegroundColor Cyan
        if (Test-Path -LiteralPath $shortcut) { Remove-Item -LiteralPath $shortcut -Force; Write-Step 'Shortcut dihapus' }
        if (Test-Path -LiteralPath $Destination) { Remove-Item -LiteralPath $Destination -Recurse -Force; Write-Step 'Folder dihapus' }
        Write-Host '  Selesai.' -ForegroundColor Green
        exit 0
    }

    Write-Host "  Memasang ITDiag dari $source" -ForegroundColor Cyan
    Write-Host "  ke $Destination"

    # --- 1. Salin ------------------------------------------------------------
    $items = @('ITDiag.ps1', 'ITDiag-GUI.ps1', 'Jalankan-Diagnosa.cmd', 'Jalankan-Diagnosa-Konsol.cmd',
               'config.json', 'README.md', 'lib', 'checks', 'fixes')
    foreach ($i in $items) {
        if (-not (Test-Path -LiteralPath (Join-Path $source $i))) {
            if ($i -eq 'config.json') { throw "config.json belum ada di $source. Salin config.example.json menjadi config.json lalu isi nilai ISI_... (config.json sengaja tidak disimpan di Git)." }
            throw "File sumber tidak ditemukan: $i"
        }
    }
    if (Test-Path -LiteralPath $Destination) {
        Remove-Item -LiteralPath $Destination -Recurse -Force
        Write-Step 'Versi lama dihapus'
    }
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    foreach ($i in $items) {
        Copy-Item -LiteralPath (Join-Path $source $i) -Destination $Destination -Recurse -Force
    }
    # Buang tanda "Mark of the Web" jika file sumber pernah diunduh/disalin dari zona Internet.
    Get-ChildItem -LiteralPath $Destination -Recurse -File | Unblock-File
    Write-Step 'File disalin'

    # --- 2. Normalkan izin (pemilik dulu, baru reset) -------------------------
    # *S-1-5-32-544 = grup Administrators (pakai SID agar tidak tergantung bahasa Windows).
    & icacls.exe $Destination /setowner '*S-1-5-32-544' /T /C /Q | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls /setowner gagal (kode $LASTEXITCODE)." }
    & icacls.exe $Destination /reset /T /C /Q | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls /reset gagal (kode $LASTEXITCODE)." }
    Write-Step 'Izin dinormalkan (pemilik Administrators, mewarisi Program Files)'

    # --- 3. Verifikasi keamanan ----------------------------------------------
    . (Join-Path $Destination 'lib\Core.ps1')
    . (Join-Path $Destination 'lib\Engine.ps1')
    $check = Test-DiagInstallSecure -Root $Destination
    if (-not $check.Secure) {
        Write-Host '  VERIFIKASI GAGAL: masih ada pihak non-admin yang bisa mengubah file:' -ForegroundColor Red
        $check.Problems | Select-Object -First 10 | ForEach-Object { Write-Host "   - $_" -ForegroundColor Red }
        exit 2
    }
    Write-Step 'Verifikasi keamanan: OK (hanya admin/SYSTEM yang bisa mengubah file)'

    # --- 4. Shortcut desktop --------------------------------------------------
    if (-not $NoShortcut) {
        $ws = New-Object -ComObject WScript.Shell
        $lnk = $ws.CreateShortcut($shortcut)
        $lnk.TargetPath       = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $lnk.Arguments        = '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "{0}"' -f (Join-Path $Destination 'ITDiag-GUI.ps1')
        $lnk.WorkingDirectory = $Destination
        $lnk.IconLocation     = (Join-Path $env:SystemRoot 'System32\perfmon.exe') + ',0'
        $lnk.Description      = 'ITDiag - Diagnosa PC'
        $lnk.Save()
        Write-Step "Shortcut dibuat: $shortcut"
    }

    Write-Host '  Selesai. Perubahan config.json berikutnya dilakukan di folder sumber lalu pasang ulang.' -ForegroundColor Green
    exit 0
}
catch {
    Write-Host "  GAGAL: $($_.Exception.Message)" -ForegroundColor Red
    exit 3
}
