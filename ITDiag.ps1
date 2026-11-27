<#
.SYNOPSIS
    ITDiag - alat diagnosa sekali-klik untuk PC kantor (versi konsol).

.DESCRIPTION
    Menjalankan semua pengecekan di folder checks\, lalu membuat laporan HTML +
    JSON di %LOCALAPPDATA%\ITDiag\reports. Laporan TIDAK dikirim ke share/server;
    laporan hanya ada di PC user.

    Bisa dijalankan user biasa. Pengecekan/perbaikan yang perlu admin otomatis
    dilewati (SKIP), atau dijalankan lewat UAC jika diminta.
    Versi GUI: ITDiag-GUI.ps1 (memakai engine yang sama).

.PARAMETER ConfigPath
    Lokasi config.json. Default: config.json di folder yang sama dengan script.

.PARAMETER ChecksPath
    Folder berisi file pengecekan. Default: checks\ di folder script.

.PARAMETER Only
    Jalankan pengecekan tertentu saja (berdasarkan Id), mis. -Only DiskSpace

.PARAMETER NoOpen
    Jangan membuka laporan HTML di browser setelah selesai.

.PARAMETER NoPause
    Jangan menunggu Enter di akhir (berguna saat dijalankan otomatis).

.PARAMETER ListFixes
    Tampilkan daftar perbaikan yang tersedia.

.PARAMETER Fix
    Jalankan satu perbaikan (berdasarkan Id), mis. -Fix FlushDns. Selalu minta
    konfirmasi kecuali ada -Yes. Perbaikan yang perlu admin akan memunculkan UAC.

.PARAMETER Yes
    Lewati konfirmasi perbaikan (dipakai oleh proses admin yang dibuka lewat UAC).

.PARAMETER ResultPath
    (Internal) tulis hasil perbaikan ke file JSON ini.

.EXAMPLE
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\ITDiag.ps1

.EXAMPLE
    .\ITDiag.ps1 -Only SystemInfo,DiskSpace -NoOpen -NoPause

.EXAMPLE
    .\ITDiag.ps1 -Fix FlushDns

.NOTES
    Exit code diagnosa: 0 = OK, 1 = ada WARN, 2 = ada FAIL, 99 = script error.
    Exit code perbaikan: 0 = berhasil, 3 = gagal/dibatalkan, 99 = script error.
    Exit code 4 = dijalankan sebagai admin dari lokasi yang tidak aman (ditolak).
#>
[CmdletBinding()]
param(
    [string]$ConfigPath,
    [string]$ChecksPath,
    [string[]]$Only,
    [switch]$NoOpen,
    [switch]$NoPause,
    [switch]$ListFixes,
    [string]$Fix,
    [switch]$Yes,
    [string]$ResultPath
)

# Catatan PS 5.1: $PSScriptRoot bisa KOSONG jika dipakai sebagai default di
# param() (terutama saat dijalankan dengan -File), jadi default diisi di sini.
$scriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$entryScript = Join-Path $scriptRoot 'ITDiag.ps1'
if (-not $ConfigPath) { $ConfigPath = Join-Path $scriptRoot 'config.json' }
if (-not $ChecksPath) { $ChecksPath = Join-Path $scriptRoot 'checks' }
$fixesPath = Join-Path $scriptRoot 'fixes'

# Catatan PS 5.1: lewat "powershell.exe -File ... -Only A,B" (termasuk dari .cmd),
# "A,B" diterima sebagai SATU teks, bukan array. Jadi dipecah sendiri di sini.
if ($Only) { $Only = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }

# Dot-source (". file") = memuat fungsi dari file lain ke script ini.
$corePath = Join-Path $scriptRoot 'lib\Core.ps1'
. $corePath
. (Join-Path $scriptRoot 'lib\Engine.ps1')
. (Join-Path $scriptRoot 'lib\Report.ps1')

$exitCode = 0

try {
    $paths = Initialize-DiagEnvironment
    Write-DiagLog -Message "===== ITDiag v$script:DiagToolVersion mulai (user: $env:USERNAME, PC: $env:COMPUTERNAME, admin: $(Test-IsAdmin)) ====="

    # Jaring pengaman: jangan berjalan dengan hak admin jika file ITDiag bisa diubah user biasa.
    if (Test-IsAdmin) {
        $security = Test-DiagInstallSecure -Root $scriptRoot
        if (-not $security.Secure) {
            Write-DiagLog -Level WARN -Message ("Ditolak berjalan sebagai admin: lokasi tidak aman:`r`n    " + ($security.Problems -join "`r`n    "))
            $msg = "Demi keamanan, ITDiag tidak mau berjalan dengan hak admin dari lokasi ini ($scriptRoot), karena file-nya bisa diubah user biasa. Pasang dengan tools\Install-ITDiag.ps1 (ke C:\Program Files\ITDiag), atau jalankan tanpa admin."
            Write-Host ''
            Write-Host "  $msg" -ForegroundColor Red
            foreach ($p in ($security.Problems | Select-Object -First 5)) { Write-Host "   - $p" -ForegroundColor DarkGray }
            if ($ResultPath) {
                try { Write-DiagTextFileNew -Path $ResultPath -Text ([pscustomobject]@{ Id = $Fix; Success = $false; Message = $msg } | ConvertTo-Json) } catch { }
            }
            if (-not $NoPause) { [void](Read-Host '  Tekan Enter untuk menutup jendela ini') }
            exit 4
        }
    }

    $config   = Get-DiagConfig -Path $ConfigPath
    $allFixes = @(Get-DiagFix -FixesPath $fixesPath)

    # =========================================================================
    # Mode 1: daftar perbaikan
    # =========================================================================
    if ($ListFixes) {
        Write-Host ''
        Write-Host '  Perbaikan yang tersedia (jalankan dengan -Fix <Id>):' -ForegroundColor Cyan
        foreach ($f in $allFixes) {
            Write-Host ('  {0,-18} {1}{2}' -f $f.Id, $f.Name, $(if ($f.RequiresAdmin) { '  [perlu admin]' } else { '' }))
        }
    }
    # =========================================================================
    # Mode 2: jalankan satu perbaikan
    # =========================================================================
    elseif ($Fix) {
        $def = $allFixes | Where-Object { $_.Id -eq $Fix } | Select-Object -First 1
        if (-not $def) { throw "Perbaikan '$Fix' tidak ditemukan. Lihat daftar dengan -ListFixes." }

        Write-Host ''
        Write-Host "  Perbaikan: $($def.Name)" -ForegroundColor Cyan
        Write-Host "  $($def.Description)"
        if ($def.RequiresAdmin -and -not (Test-IsAdmin)) {
            Write-Host '  Perbaikan ini memerlukan hak admin (lewat dialog UAC).' -ForegroundColor Yellow
        }

        $go = $Yes
        if (-not $go) {
            $answer = Read-Host '  Lanjutkan? (Y/N)'
            $go = $answer -match '^(y|ya|yes)$'
        }

        if (-not $go) {
            $result = [pscustomobject]@{ Id = $def.Id; Name = $def.Name; Success = $false; Message = 'Dibatalkan oleh user.'; Data = $null; DurationMs = 0 }
        }
        elseif ($def.RequiresAdmin -and -not (Test-IsAdmin)) {
            $result = Invoke-DiagFixElevated -Fix $def -EntryScript $entryScript -ConfigPath $ConfigPath
        }
        else {
            $result = Invoke-DiagFix -Fix $def -Config $config -CorePath $corePath
        }

        if ($ResultPath) {
            # CreateNew: menolak menimpa file/link yang sudah ada di folder milik user.
            Write-DiagTextFileNew -Path $ResultPath -Text ($result | ConvertTo-Json -Depth 5)
        }
        Write-Host ''
        if ($result.Success) { Write-Host "  BERHASIL: $($result.Message)" -ForegroundColor Green }
        else { Write-Host "  TIDAK BERHASIL: $($result.Message)" -ForegroundColor Yellow }
        $exitCode = if ($result.Success) { 0 } else { 3 }
    }
    # =========================================================================
    # Mode 3 (default): diagnosa
    # =========================================================================
    else {
        Write-Host ''
        Write-Host '  ITDiag - Diagnosa PC' -ForegroundColor Cyan
        Write-Host '  Mohon tunggu, sedang memeriksa PC Anda...' -ForegroundColor Cyan
        Write-Host ''

        $placeholders = @(Get-DiagConfigPlaceholder -Node $config)
        if ($placeholders.Count -gt 0) {
            $msg = 'config.json belum lengkap: ' + ($placeholders -join ', ')
            Write-DiagLog -Level WARN -Message $msg
            Write-Host "  [Catatan untuk IT] $msg" -ForegroundColor DarkYellow
            Write-Host ''
        }

        # Callback tampilan: engine tidak tahu soal layar, script ini yang menampilkan.
        $onStart = {
            param($Check)
            Write-Host ('  {0,-42}' -f $Check.Name) -NoNewline
        }
        $onDone = {
            param($Check, $Result)
            Write-Host ('[{0}]' -f $Result.Status) -ForegroundColor (Get-DiagStatusColor $Result.Status)
        }

        $run = Invoke-DiagRun -Config $config -ChecksPath $ChecksPath -CorePath $corePath `
            -Only $Only -OnCheckStart $onStart -OnCheckDone $onDone

        if ($run.Results.Count -eq 0) {
            Write-Host '  Tidak ada pengecekan yang ditemukan/dipilih.' -ForegroundColor Yellow
        }

        # --- Ringkasan untuk user --------------------------------------------
        Write-Host ''
        Write-Host ('  HASIL: {0}' -f $script:DiagHeadline[$run.Overall]) -ForegroundColor (Get-DiagStatusColor $run.Overall)
        $suggested = @()
        foreach ($r in ($run.Results | Where-Object { $_.Status -in @('FAIL', 'WARN') })) {
            Write-Host ('   - {0}: {1}' -f $r.Name, $r.Message) -ForegroundColor (Get-DiagStatusColor $r.Status)
            if ($r.Advice) { Write-Host ('     Saran: {0}' -f $r.Advice) }
            $suggested += @($r.FixIds)
        }

        # --- Perbaikan yang disarankan (TIDAK dijalankan otomatis) ------------
        $suggested = @($suggested | Where-Object { $_ } | Select-Object -Unique)
        $known = @($allFixes | Where-Object { $suggested -contains $_.Id })
        if ($known.Count -gt 0) {
            Write-Host ''
            Write-Host '  Perbaikan yang bisa dicoba (lebih mudah lewat versi GUI):' -ForegroundColor Cyan
            foreach ($f in $known) {
                Write-Host ('   - {0}{1}: Jalankan-Diagnosa-Konsol.cmd -Fix {2}' -f $f.Name, $(if ($f.RequiresAdmin) { ' [perlu admin]' } else { '' }), $f.Id)
            }
        }
        Write-Host ''

        # --- Simpan laporan di PC ini saja (tidak dikirim ke share) ----------
        $files = Save-DiagReport -Run $run -Directory $paths.Reports
        Write-DiagLog -Message "Laporan lokal: $($files.Html)"
        Write-Host "  Laporan tersimpan di PC Anda: $($files.Html)"

        if (-not $NoOpen) {
            try { Start-Process -FilePath $files.Html -ErrorAction Stop }
            catch { Write-DiagLog -Level WARN -Message 'Gagal membuka laporan HTML' -ErrorRecord $_ }
        }

        $exitCode = switch ($run.Overall) { 'FAIL' { 2 } 'WARN' { 1 } default { 0 } }
        Write-DiagLog -Message "Selesai. Status: $($run.Overall), durasi $($run.DurationSec) detik"
    }
}
catch {
    # Pengaman terakhir: error apa pun di luar pengecekan tetap ditangani dengan sopan.
    $exitCode = 99
    Write-DiagLog -Level ERROR -Message 'Script berhenti karena error' -ErrorRecord $_
    Write-Host ''
    Write-Host '  Maaf, alat diagnosa mengalami masalah dan berhenti.' -ForegroundColor Red
    Write-Host "  Pesan: $(Get-DiagErrorMessage $_)" -ForegroundColor Red
    if ($script:DiagLogFile) {
        Write-Host "  Mohon hubungi tim IT dan sebutkan file log ini: $script:DiagLogFile"
    }
    if ($ResultPath) {
        try {
            Write-DiagTextFileNew -Path $ResultPath -Text ([pscustomobject]@{ Id = $Fix; Success = $false; Message = (Get-DiagErrorMessage $_) } | ConvertTo-Json)
        }
        catch { }
    }
}

if (-not $NoPause) {
    Write-Host ''
    [void](Read-Host '  Tekan Enter untuk menutup jendela ini')
}
exit $exitCode
