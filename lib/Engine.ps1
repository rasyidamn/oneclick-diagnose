# =============================================================================
# lib/Engine.ps1 - Mesin penjalan pengecekan
#
# Isi: lokasi folder kerja, log, pembacaan config, timeout, penemuan
# pengecekan, dan Invoke-DiagRun (fungsi utama yang kelak juga dipanggil GUI).
# Engine ini TIDAK menulis apa pun ke layar; tampilan diserahkan ke pemanggil
# lewat callback -OnCheckStart / -OnCheckDone.
# =============================================================================

$script:DiagToolVersion = '0.3.0'
$script:DiagLogFile     = $null
$script:DiagStatusRank  = @{ 'OK' = 0; 'SKIP' = 0; 'WARN' = 1; 'FAIL' = 2 }

# -----------------------------------------------------------------------------
# Folder kerja & log
# -----------------------------------------------------------------------------
function Initialize-DiagEnvironment {
    <#
    .SYNOPSIS
    Membuat %LOCALAPPDATA%\ITDiag\{reports,logs} dan menyiapkan file log harian.
    #>
    $base = $env:LOCALAPPDATA
    if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:TEMP }
    $root = Join-Path $base 'ITDiag'

    $paths = [pscustomobject]@{
        Root    = $root
        Reports = Join-Path $root 'reports'
        Logs    = Join-Path $root 'logs'
        LogFile = $null
    }

    foreach ($dir in @($paths.Reports, $paths.Logs)) {
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null
        }
    }

    $paths.LogFile = Join-Path $paths.Logs ('ITDiag_{0}.log' -f (Get-Date -Format 'yyyyMMdd'))
    $script:DiagLogFile = $paths.LogFile
    return $paths
}

function Write-DiagLog {
    <#
    .SYNOPSIS
    Menulis satu baris ke file log. Tidak pernah melempar error (log tidak boleh
    menjadi penyebab script berhenti).
    #>
    param(
        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level = 'INFO',

        [Parameter(Mandatory = $true)]
        [string]$Message,

        [System.Management.Automation.ErrorRecord]$ErrorRecord
    )

    if (-not $script:DiagLogFile) { return }

    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    if ($ErrorRecord) {
        $line += "`r`n    Exception : " + $ErrorRecord.Exception.ToString()
        if ($ErrorRecord.ScriptStackTrace) {
            $line += "`r`n    Stack     : " + ($ErrorRecord.ScriptStackTrace -replace "`r?`n", "`r`n                ")
        }
    }

    try {
        Add-Content -LiteralPath $script:DiagLogFile -Value $line -Encoding UTF8 -ErrorAction Stop
    }
    catch {
        # Sengaja diam: kalau log pun gagal ditulis, tidak ada lagi yang bisa dilakukan.
    }
}

# -----------------------------------------------------------------------------
# Config
# -----------------------------------------------------------------------------
function Get-DiagConfig {
    <#
    .SYNOPSIS
    Membaca config.json. Melempar error berbahasa Indonesia jika tidak valid.
    #>
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "File config tidak ditemukan: $Path. Salin config.example.json menjadi config.json di folder yang sama, lalu isi nilai ISI_..."
    }

    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    try {
        return ($raw | ConvertFrom-Json -ErrorAction Stop)
    }
    catch {
        throw ("config.json tidak valid. Periksa tanda koma, tanda kutip, dan backslash ganda (\\). Detail: {0}" -f $_.Exception.Message)
    }
}

function Get-DiagConfigPlaceholder {
    <#
    .SYNOPSIS
    Mengembalikan daftar nama setting yang masih berisi "ISI_..." (belum diisi).
    #>
    param($Node, [string]$Prefix = '')

    $found = @()
    if ($null -eq $Node) { return $found }

    if ($Node -is [string]) {
        if ($Node.StartsWith('ISI_')) { $found += $Prefix }
    }
    elseif ($Node -is [System.Collections.IEnumerable]) {
        $i = 0
        foreach ($item in $Node) {
            $found += Get-DiagConfigPlaceholder -Node $item -Prefix ('{0}[{1}]' -f $Prefix, $i)
            $i++
        }
    }
    elseif ($Node -is [System.Management.Automation.PSCustomObject]) {
        foreach ($prop in $Node.PSObject.Properties) {
            $name = if ($Prefix) { "$Prefix.$($prop.Name)" } else { $prop.Name }
            $found += Get-DiagConfigPlaceholder -Node $prop.Value -Prefix $name
        }
    }
    return $found
}

# -----------------------------------------------------------------------------
# Timeout: menjalankan scriptblock di runspace terpisah
# -----------------------------------------------------------------------------
function Invoke-WithTimeout {
    <#
    .SYNOPSIS
    Menjalankan scriptblock di runspace terpisah dan menunggunya maksimal
    TimeoutSec detik.
    .DESCRIPTION
    Kenapa runspace dan bukan Start-Job? Start-Job membuka proses powershell.exe
    baru (lambat, 1-2 detik per pengecekan). Runspace adalah "PowerShell kedua"
    di dalam proses yang sama: cepat, dan bisa kita tinggalkan jika macet.

    Hasil: objek { TimedOut, Output, Errors }.
    Error fatal di dalam scriptblock DILEMPAR ULANG ke pemanggil.
    #>
    param(
        [Parameter(Mandatory = $true)][scriptblock]$ScriptBlock,
        [object[]]$ArgumentList = @(),
        [int]$TimeoutSec = 20,
        [string[]]$PreloadScripts = @()
    )

    $runspace = [runspacefactory]::CreateRunspace()
    # STA (Single-Threaded Apartment) diperlukan oleh objek COM seperti
    # Microsoft.Update.Session dan Shell.Application, juga oleh WinForms.
    $runspace.ApartmentState = [System.Threading.ApartmentState]::STA
    $runspace.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $runspace
    $timedOut = $false

    try {
        # 1) Muat helper (mis. Core.ps1) supaya New-CheckResult dkk. tersedia.
        foreach ($file in $PreloadScripts) {
            $code = Get-Content -LiteralPath $file -Raw -Encoding UTF8
            [void]$ps.AddScript($code)
            [void]$ps.Invoke()
            $ps.Commands.Clear()
        }

        # 2) Jalankan scriptblock utama dengan argumen.
        [void]$ps.AddScript($ScriptBlock.ToString())
        foreach ($arg in $ArgumentList) { [void]$ps.AddArgument($arg) }

        $async = $ps.BeginInvoke()
        if ($async.AsyncWaitHandle.WaitOne([int]($TimeoutSec * 1000))) {
            $output = $ps.EndInvoke($async)   # melempar error jika scriptblock 'throw'
            return [pscustomobject]@{
                TimedOut = $false
                Output   = @($output)
                Errors   = @($ps.Streams.Error)
            }
        }

        # Waktu habis: minta berhenti TANPA menunggu (BeginStop), lalu lanjut.
        $timedOut = $true
        [void]$ps.BeginStop($null, $null)
        return [pscustomobject]@{
            TimedOut = $true
            Output   = @()
            Errors   = @()
        }
    }
    finally {
        # Runspace yang macet tidak di-Dispose, karena Dispose bisa ikut menunggu
        # (dan membuat script kita ikut macet). Ia akan hilang saat proses selesai.
        if (-not $timedOut) {
            $ps.Dispose()
            $runspace.Dispose()
        }
    }
}

function Get-DiagErrorMessage {
    <#
    .SYNOPSIS
    Mengambil pesan error paling dalam (error dari runspace sering dibungkus).
    #>
    param($ErrorRecord)

    $ex = $ErrorRecord.Exception
    while ($ex.InnerException) { $ex = $ex.InnerException }
    return $ex.Message
}

# -----------------------------------------------------------------------------
# Penemuan & eksekusi pengecekan
# -----------------------------------------------------------------------------
function Get-DiagCheck {
    <#
    .SYNOPSIS
    Membaca semua checks\*.ps1 (urut nama file) dan mengembalikan definisinya.
    File yang rusak tidak menghentikan proses; ia ditandai LoadError.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$ChecksPath,
        [string[]]$Only
    )

    $files = Get-ChildItem -LiteralPath $ChecksPath -Filter '*.ps1' -File -ErrorAction Stop |
        Sort-Object Name

    foreach ($file in $files) {
        $check = [pscustomobject]@{
            Id            = $file.BaseName
            Name          = $file.BaseName
            TimeoutSec    = 0
            RequiresAdmin = $false
            Script        = $null
            SourceFile    = $file.FullName
            LoadError     = $null
        }

        try {
            $def = & $file.FullName
            if ($def -isnot [hashtable]) { throw 'File tidak mengembalikan hashtable @{ ... }.' }
            foreach ($key in @('Id', 'Name', 'Script')) {
                if (-not $def.ContainsKey($key)) { throw "Key '$key' tidak ada." }
            }
            if ($def.Script -isnot [scriptblock]) { throw "Key 'Script' harus berupa scriptblock { ... }." }

            $check.Id            = [string]$def.Id
            $check.Name          = [string]$def.Name
            $check.Script        = $def.Script
            $check.RequiresAdmin = [bool]$def.RequiresAdmin
            if ($def.TimeoutSec) { $check.TimeoutSec = [int]$def.TimeoutSec }
        }
        catch {
            $check.LoadError = Get-DiagErrorMessage $_
            Write-DiagLog -Level ERROR -Message "Gagal memuat pengecekan $($file.Name)" -ErrorRecord $_
        }

        if ($Only -and ($Only -notcontains $check.Id)) { continue }
        $check
    }
}

function Invoke-DiagCheck {
    <#
    .SYNOPSIS
    Menjalankan SATU pengecekan dengan timeout + try/catch. Selalu mengembalikan
    objek hasil; tidak pernah melempar error.
    #>
    param(
        [Parameter(Mandatory = $true)]$Check,
        [Parameter(Mandatory = $true)]$Config,
        [Parameter(Mandatory = $true)][string]$CorePath,
        [bool]$IsAdmin = $false,
        [int]$DefaultTimeoutSec = 20
    )

    $timeout = if ($Check.TimeoutSec -gt 0) { $Check.TimeoutSec } else { $DefaultTimeoutSec }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $result = $null

    try {
        if ($Check.LoadError) {
            $result = New-CheckResult -Status FAIL `
                -Message 'Pengecekan ini tidak dapat dijalankan karena file-nya rusak.' `
                -Advice 'Laporkan ke tim IT.' `
                -Data ([ordered]@{ File = $Check.SourceFile; Error = $Check.LoadError })
        }
        elseif ($Check.RequiresAdmin -and -not $IsAdmin) {
            $result = New-CheckResult -Status SKIP `
                -Message 'Dilewati: pengecekan ini perlu hak admin.' `
                -Advice 'Tidak perlu tindakan dari Anda. Tim IT dapat menjalankannya dengan akun admin.'
        }
        else {
            $run = Invoke-WithTimeout -ScriptBlock $Check.Script -ArgumentList @(, $Config) `
                -TimeoutSec $timeout -PreloadScripts @($CorePath)

            if ($run.TimedOut) {
                Write-DiagLog -Level WARN -Message "[$($Check.Id)] timeout setelah $timeout detik"
                $result = New-CheckResult -Status FAIL `
                    -Message "Pengecekan tidak selesai dalam $timeout detik." `
                    -Advice 'Coba jalankan ulang. Jika terus terjadi, laporkan ke tim IT.' `
                    -Data ([ordered]@{ TimeoutSec = $timeout })
            }
            else {
                foreach ($err in $run.Errors) {
                    Write-DiagLog -Level WARN -Message "[$($Check.Id)] error non-fatal: $err"
                }
                $result = $run.Output |
                    Where-Object { $null -ne $_ -and $_.PSObject.Properties['Status'] -and $_.PSObject.Properties['Message'] } |
                    Select-Object -Last 1

                if (-not $result) {
                    $result = New-CheckResult -Status FAIL `
                        -Message 'Pengecekan selesai tetapi tidak memberikan hasil.' `
                        -Advice 'Laporkan ke tim IT.'
                }
            }
        }
    }
    catch {
        Write-DiagLog -Level ERROR -Message "[$($Check.Id)] error fatal" -ErrorRecord $_
        $result = New-CheckResult -Status FAIL `
            -Message 'Pengecekan mengalami kesalahan tak terduga.' `
            -Advice 'Coba jalankan ulang. Jika terus terjadi, kirim laporan ini ke tim IT.' `
            -Data ([ordered]@{ Error = (Get-DiagErrorMessage $_) })
    }

    $sw.Stop()
    $result.Id         = $Check.Id
    $result.Name       = $Check.Name
    $result.DurationMs = [int]$sw.ElapsedMilliseconds
    if (-not $result.PSObject.Properties['FixIds']) {
        $result | Add-Member -NotePropertyName FixIds -NotePropertyValue @()
    }
    Write-DiagLog -Level INFO -Message ('[{0}] {1} ({2} ms) {3}' -f $result.Id, $result.Status, $result.DurationMs, $result.Message)
    return $result
}

function Get-DiagOverallStatus {
    <#
    .SYNOPSIS
    Status keseluruhan = status terburuk. SKIP tidak memperburuk status.
    #>
    param([object[]]$Results)

    $ran = @($Results | Where-Object { $_.Status -ne 'SKIP' })
    if ($ran.Count -eq 0) { return 'SKIP' }

    $worst = 'OK'
    foreach ($r in $ran) {
        if ($script:DiagStatusRank[$r.Status] -gt $script:DiagStatusRank[$worst]) { $worst = $r.Status }
    }
    return $worst
}

function Invoke-DiagRun {
    <#
    .SYNOPSIS
    Menjalankan semua pengecekan dan mengembalikan satu objek "run" lengkap.
    .DESCRIPTION
    Inilah fungsi yang nanti dipanggil oleh GUI (tombol "Mulai Diagnosa") dan
    mode remote. Tampilan diatur lewat callback, bukan di sini.
    #>
    param(
        [Parameter(Mandatory = $true)]$Config,
        [Parameter(Mandatory = $true)][string]$ChecksPath,
        [Parameter(Mandatory = $true)][string]$CorePath,
        [string[]]$Only,
        [scriptblock]$OnCheckStart,   # param($Check)
        [scriptblock]$OnCheckDone     # param($Check, $Result)
    )

    $started  = Get-Date
    $isAdmin  = Test-IsAdmin
    $defaultTimeout = [int](Get-ConfigNumber $Config.TimeoutSec.Default 20)

    $checks = @(Get-DiagCheck -ChecksPath $ChecksPath -Only $Only)
    $results = @()
    foreach ($check in $checks) {
        if ($OnCheckStart) { & $OnCheckStart $check }
        $r = Invoke-DiagCheck -Check $check -Config $Config -CorePath $CorePath `
            -IsAdmin $isAdmin -DefaultTimeoutSec $defaultTimeout
        $results += $r
        if ($OnCheckDone) { & $OnCheckDone $check $r }
    }

    $finished = Get-Date
    [pscustomobject]@{
        ToolVersion  = $script:DiagToolVersion
        ComputerName = $env:COMPUTERNAME
        UserName     = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        IsAdmin      = $isAdmin
        StartedAt    = $started.ToString('yyyy-MM-ddTHH:mm:ss')     # string ISO: rapi di JSON
        FinishedAt   = $finished.ToString('yyyy-MM-ddTHH:mm:ss')
        DurationSec  = [math]::Round(($finished - $started).TotalSeconds, 1)
        Overall      = Get-DiagOverallStatus -Results $results
        Counts       = [ordered]@{
            OK   = @($results | Where-Object Status -eq 'OK').Count
            WARN = @($results | Where-Object Status -eq 'WARN').Count
            FAIL = @($results | Where-Object Status -eq 'FAIL').Count
            SKIP = @($results | Where-Object Status -eq 'SKIP').Count
        }
        Results      = $results
    }
}

# -----------------------------------------------------------------------------
# Perbaikan (fixes\*.ps1)
# -----------------------------------------------------------------------------
function Get-DiagFix {
    <#
    .SYNOPSIS
    Membaca semua fixes\*.ps1 dan mengembalikan definisinya (hashtable -> objek).
    #>
    param([Parameter(Mandatory = $true)][string]$FixesPath)

    if (-not (Test-Path -LiteralPath $FixesPath)) { return }
    foreach ($file in (Get-ChildItem -LiteralPath $FixesPath -Filter '*.ps1' -File | Sort-Object Name)) {
        try {
            $def = & $file.FullName
            if ($def -isnot [hashtable] -or -not $def.Id -or $def.Script -isnot [scriptblock]) {
                throw 'Format perbaikan tidak valid (butuh @{ Id; Name; Description; Script }).'
            }
            [pscustomobject]@{
                Id            = [string]$def.Id
                Name          = [string]$def.Name
                Description   = [string]$def.Description
                RequiresAdmin = [bool]$def.RequiresAdmin
                TimeoutSec    = $(if ($def.TimeoutSec) { [int]$def.TimeoutSec } else { 60 })
                Script        = $def.Script
                SourceFile    = $file.FullName
            }
        }
        catch {
            Write-DiagLog -Level ERROR -Message "Gagal memuat perbaikan $($file.Name)" -ErrorRecord $_
        }
    }
}

function Invoke-DiagFix {
    <#
    .SYNOPSIS
    Menjalankan SATU perbaikan di proses ini (timeout + try/catch). Tidak pernah
    melempar error. Jika perlu admin dan proses ini bukan admin, langsung gagal
    dengan pesan; pemanggil dapat memakai Invoke-DiagFixElevated.
    #>
    param(
        [Parameter(Mandatory = $true)]$Fix,
        [Parameter(Mandatory = $true)]$Config,
        [Parameter(Mandatory = $true)][string]$CorePath
    )

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    Write-DiagLog -Message "[FIX $($Fix.Id)] mulai (admin: $(Test-IsAdmin))"
    try {
        if ($Fix.RequiresAdmin -and -not (Test-IsAdmin)) {
            $result = New-FixResult -Success $false -Message 'Perbaikan ini memerlukan hak admin.'
        }
        else {
            $run = Invoke-WithTimeout -ScriptBlock $Fix.Script -ArgumentList @(, $Config) `
                -TimeoutSec $Fix.TimeoutSec -PreloadScripts @($CorePath)
            if ($run.TimedOut) {
                $result = New-FixResult -Success $false -Message "Perbaikan tidak selesai dalam $($Fix.TimeoutSec) detik."
            }
            else {
                foreach ($err in $run.Errors) { Write-DiagLog -Level WARN -Message "[FIX $($Fix.Id)] error non-fatal: $err" }
                $result = $run.Output | Where-Object { $null -ne $_ -and $_.PSObject.Properties['Success'] } | Select-Object -Last 1
                if (-not $result) { $result = New-FixResult -Success $false -Message 'Perbaikan selesai tanpa memberikan hasil.' }
            }
        }
    }
    catch {
        Write-DiagLog -Level ERROR -Message "[FIX $($Fix.Id)] error fatal" -ErrorRecord $_
        $result = New-FixResult -Success $false -Message ('Perbaikan gagal: ' + (Get-DiagErrorMessage $_))
    }

    $sw.Stop()
    $result.Id = $Fix.Id
    $result.Name = $Fix.Name
    $result.DurationMs = [int]$sw.ElapsedMilliseconds
    Write-DiagLog -Message ('[FIX {0}] {1}: {2}' -f $Fix.Id, $(if ($result.Success) { 'BERHASIL' } else { 'GAGAL' }), $result.Message)
    return $result
}

function Invoke-DiagFixElevated {
    <#
    .SYNOPSIS
    Menjalankan perbaikan lewat proses PowerShell baru dengan hak admin (UAC).
    .DESCRIPTION
    Windows menampilkan dialog UAC. Jika user bukan admin, dialog itu meminta
    username/password admin (IT bisa mengetikkannya di PC user). Proses admin
    menulis hasilnya ke file JSON, lalu file itu dibaca di sini.
    #>
    param(
        [Parameter(Mandatory = $true)]$Fix,
        [Parameter(Mandatory = $true)][string]$EntryScript,
        [string]$ConfigPath
    )

    # Jaring pengaman: jangan pernah meminta hak admin untuk script yang bisa diubah user biasa.
    $security = Test-DiagInstallSecure -Root (Split-Path -Parent $EntryScript)
    if (-not $security.Secure) {
        Write-DiagLog -Level WARN -Message ("[FIX $($Fix.Id)] UAC ditolak: lokasi ITDiag tidak aman:`r`n    " + ($security.Problems -join "`r`n    "))
        return [pscustomobject]@{
            Id = $Fix.Id; Name = $Fix.Name; Success = $false; Data = $null; DurationMs = 0
            Message = "Demi keamanan, perbaikan yang memerlukan admin hanya bisa dijalankan jika ITDiag dipasang di lokasi yang hanya bisa diubah admin (C:\Program Files\ITDiag, lewat tools\Install-ITDiag.ps1). Lokasi sekarang: $(Split-Path -Parent $EntryScript)"
        }
    }

    $resultFile = Join-Path ([System.IO.Path]::GetTempPath()) ("ITDiag_fix_{0}_{1}.json" -f $Fix.Id, [guid]::NewGuid().ToString('N'))
    $argList = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Fix {1} -Yes -NoPause -ResultPath "{2}"' -f $EntryScript, $Fix.Id, $resultFile
    if ($ConfigPath) { $argList += ' -ConfigPath "{0}"' -f $ConfigPath }

    Write-DiagLog -Message "[FIX $($Fix.Id)] meminta hak admin (UAC)"
    try {
        $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs -Wait -PassThru -ErrorAction Stop
    }
    catch {
        # Paling sering: user menekan "No" di dialog UAC.
        Write-DiagLog -Level WARN -Message "[FIX $($Fix.Id)] UAC dibatalkan/gagal: $(Get-DiagErrorMessage $_)"
        return [pscustomobject]@{ Id = $Fix.Id; Name = $Fix.Name; Success = $false; Message = 'Dibatalkan: izin admin tidak diberikan.'; Data = $null; DurationMs = 0 }
    }

    try {
        if (Test-Path -LiteralPath $resultFile) {
            $r = Get-Content -LiteralPath $resultFile -Raw -Encoding UTF8 | ConvertFrom-Json
            return $r
        }
        return [pscustomobject]@{ Id = $Fix.Id; Name = $Fix.Name; Success = $false; Message = "Proses admin selesai (kode $($proc.ExitCode)) tanpa hasil."; Data = $null; DurationMs = 0 }
    }
    finally {
        Remove-Item -LiteralPath $resultFile -ErrorAction SilentlyContinue
    }
}

# -----------------------------------------------------------------------------
# Keamanan lokasi pemasangan
# -----------------------------------------------------------------------------
function Resolve-DiagSid([string]$Sid) {
    try { return (New-Object System.Security.Principal.SecurityIdentifier($Sid)).Translate([System.Security.Principal.NTAccount]).Value }
    catch { return $Sid }
}

function Test-DiagInstallSecure {
    <#
    .SYNOPSIS
    Memeriksa apakah file ITDiag hanya bisa diubah oleh admin/SYSTEM/TrustedInstaller.
    .DESCRIPTION
    Kenapa penting: perbaikan admin (UAC) dan "Run as administrator" menjalankan
    script dari folder ini dengan hak admin. Jika user biasa bisa mengubah script
    di folder ini, kode sisipan ikut berjalan sebagai admin.

    BATASAN (jujur): pemeriksaan ini tidak melindungi dari script yang SUDAH
    diubah, karena penyerang juga bisa menghapus pemeriksaan ini. Ini jaring
    pengaman agar IT tidak TIDAK SENGAJA memakai fitur admin dari lokasi yang
    tidak aman. Perlindungan sebenarnya = pasang di C:\Program Files\ITDiag.

    Hasil: { Secure, Root, Problems[] }
    #>
    param([Parameter(Mandatory = $true)][string]$Root)

    $safeSids = @(
        'S-1-5-32-544',                                                   # BUILTIN\Administrators
        'S-1-5-18',                                                       # NT AUTHORITY\SYSTEM
        'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'  # NT SERVICE\TrustedInstaller
    )
    # Hak yang memungkinkan mengubah/menambah/menghapus file atau izinnya.
    # Ditambah "generic" ALL (0x10000000) dan WRITE (0x40000000) yang bisa muncul di ACL.
    $dangerMask = [int]([System.Security.AccessControl.FileSystemRights]'WriteData, AppendData, Delete, DeleteSubdirectoriesAndFiles, ChangePermissions, TakeOwnership') -bor 0x10000000 -bor 0x40000000

    $items = @()
    foreach ($sub in @('', 'lib', 'checks', 'fixes')) {
        $p = if ($sub) { Join-Path $Root $sub } else { $Root }
        if (Test-Path -LiteralPath $p) { $items += Get-Item -LiteralPath $p -Force }
    }
    $items += @(Get-ChildItem -LiteralPath $Root -Recurse -File -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in @('.ps1', '.json', '.cmd') })

    $problems = @()
    foreach ($it in $items) {
        try {
            $acl = Get-Acl -LiteralPath $it.FullName -ErrorAction Stop
            $owner = $acl.GetOwner([System.Security.Principal.SecurityIdentifier]).Value
            if ($safeSids -notcontains $owner) {
                $problems += '{0}: pemilik {1}' -f $it.FullName, (Resolve-DiagSid $owner)
            }
            foreach ($ace in $acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier])) {
                if ($ace.AccessControlType -ne [System.Security.AccessControl.AccessControlType]::Allow) { continue }
                # InheritOnly = hanya "template" untuk anak, tidak berlaku pada objek ini.
                if ($ace.PropagationFlags -band [System.Security.AccessControl.PropagationFlags]::InheritOnly) { continue }
                $sid = $ace.IdentityReference.Value
                if ($safeSids -contains $sid) { continue }
                if (([int]$ace.FileSystemRights) -band $dangerMask) {
                    $problems += '{0}: {1} boleh mengubah ({2})' -f $it.FullName, (Resolve-DiagSid $sid), $ace.FileSystemRights
                }
            }
        }
        catch {
            $problems += '{0}: ACL tidak dapat dibaca ({1})' -f $it.FullName, $_.Exception.Message
        }
    }

    [pscustomobject]@{
        Secure   = ($problems.Count -eq 0)
        Root     = $Root
        Problems = @($problems | Select-Object -Unique)
    }
}
