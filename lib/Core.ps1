# =============================================================================
# lib/Core.ps1 - Helper yang dipakai OLEH PENGECEKAN (checks/*.ps1)
#
# File ini sengaja kecil dan mandiri: isinya dimuat ke dalam setiap runspace
# tempat pengecekan berjalan (lihat Invoke-WithTimeout di Engine.ps1), dan
# nanti juga bisa dikirim ke PC lain untuk mode remote (Invoke-Command).
# Karena itu: JANGAN taruh di sini kode yang menulis file, membaca $PSScriptRoot,
# atau bergantung pada variabel global milik ITDiag.ps1.
# =============================================================================

function New-CheckResult {
    <#
    .SYNOPSIS
    Membuat objek hasil pengecekan dengan bentuk yang seragam.
    .DESCRIPTION
    Semua pengecekan WAJIB mengembalikan objek dari fungsi ini. Id, Name, dan
    DurationMs akan diisi otomatis oleh engine, jadi pengecekan cukup mengisi
    Status, Message, Advice, dan Data.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('OK', 'WARN', 'FAIL', 'SKIP')]
        [string]$Status,

        [Parameter(Mandatory = $true)]
        [string]$Message,

        [string]$Advice = '',

        # Data teknis bebas (sebaiknya [ordered]@{...}) untuk tim IT.
        $Data = $null,

        # Id perbaikan (file di fixes\) yang relevan untuk hasil ini, mis. 'FlushDns'.
        # GUI menampilkannya sebagai tombol; perbaikan TIDAK pernah dijalankan otomatis.
        [string[]]$FixId = @()
    )

    [pscustomobject]@{
        Id         = ''
        Name       = ''
        Status     = $Status
        Message    = $Message
        Advice     = $Advice
        Data       = $Data
        FixIds     = @($FixId | Where-Object { $_ })   # buang null/kosong
        DurationMs = 0
    }
}

function New-FixResult {
    <#
    .SYNOPSIS
    Objek hasil perbaikan (fixes\*.ps1) dengan bentuk seragam.
    #>
    param(
        [Parameter(Mandatory = $true)][bool]$Success,
        [Parameter(Mandatory = $true)][string]$Message,
        $Data = $null
    )

    [pscustomobject]@{
        Id         = ''
        Name       = ''
        Success    = $Success
        Message    = $Message
        Data       = $Data
        DurationMs = 0
    }
}

function Test-ConfigValue {
    <#
    .SYNOPSIS
    $true jika nilai config sudah diisi (tidak kosong dan tidak berawalan "ISI_").
    #>
    param($Value)

    if ($null -eq $Value) { return $false }
    $text = [string]$Value
    if ([string]::IsNullOrWhiteSpace($text)) { return $false }
    return -not $text.StartsWith('ISI_')
}

function Get-ConfigNumber {
    <#
    .SYNOPSIS
    Membaca angka dari config; pakai nilai Default jika kosong/tidak valid.
    #>
    param(
        $Value,
        [double]$Default
    )

    $number = 0.0
    if ($null -ne $Value -and
        [double]::TryParse([string]$Value,
            [System.Globalization.NumberStyles]::Float,
            [System.Globalization.CultureInfo]::InvariantCulture,
            [ref]$number)) {
        return $number
    }
    return $Default
}

function Test-IsAdmin {
    <#
    .SYNOPSIS
    $true jika proses ini berjalan dengan hak administrator (elevated).
    #>
    $identity  = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object System.Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
}

# -----------------------------------------------------------------------------
# Helper jaringan (dipakai 02-Network dan 03-Connectivity)
# -----------------------------------------------------------------------------
function Select-DiagIPv4 {
    <#
    .SYNOPSIS
    Menyaring daftar alamat dan hanya menyisakan IPv4 (mis. membuang fe80::...).
    #>
    param($Address)
    return @(@($Address) | Where-Object { [string]$_ -match '^\d{1,3}(\.\d{1,3}){3}$' })
}

function Invoke-DiagPing {
    <#
    .SYNOPSIS
    Ping ke Target maksimal Count kali; berhenti di balasan pertama yang sukses.
    .DESCRIPTION
    Memakai kelas .NET System.Net.NetworkInformation.Ping karena timeout-nya bisa
    diatur dalam milidetik. Test-Connection di PS 5.1 lebih lambat dan timeout-nya
    tidak bisa diatur.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Target,
        [int]$Count = 2,
        [int]$TimeoutMs = 1000
    )

    $ping = New-Object System.Net.NetworkInformation.Ping
    $rtt = $null
    $lastStatus = ''
    $err = ''
    try {
        for ($i = 0; $i -lt $Count; $i++) {
            try {
                $reply = $ping.Send($Target, $TimeoutMs)
                $lastStatus = [string]$reply.Status
                if ($reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                    $rtt = [int]$reply.RoundtripTime
                    break
                }
            }
            catch {
                # Mis. nama host tidak dapat di-resolve -> PingException
                $ex = $_.Exception
                while ($ex.InnerException) { $ex = $ex.InnerException }
                $err = $ex.Message
                break
            }
        }
    }
    finally {
        $ping.Dispose()
    }

    [pscustomobject]@{
        Target      = $Target
        Success     = ($null -ne $rtt)
        RoundtripMs = $rtt
        Status      = $lastStatus
        Error       = $err
    }
}

function Invoke-DiagResolve {
    <#
    .SYNOPSIS
    Menerjemahkan nama (DNS) menjadi alamat IP lewat server DNS PC ini.
    .DESCRIPTION
    -DnsOnly     : hanya bertanya ke DNS (tidak memakai NetBIOS/LLMNR), jadi yang
                   diuji memang DNS-nya.
    -QuickTimeout: tidak menunggu terlalu lama jika DNS tidak menjawab.
    #>
    param([Parameter(Mandatory = $true)][string]$Name)

    try {
        $records = Resolve-DnsName -Name $Name -DnsOnly -QuickTimeout -ErrorAction Stop
        $ips = @($records |
            Where-Object { $_.PSObject.Properties['IPAddress'] -and $_.IPAddress } |
            ForEach-Object { [string]$_.IPAddress } |
            Select-Object -Unique)
        [pscustomobject]@{
            Name      = $Name
            Success   = ($ips.Count -gt 0)
            Addresses = $ips
            Error     = $(if ($ips.Count -eq 0) { 'Tidak ada alamat IP dalam jawaban DNS' } else { '' })
        }
    }
    catch {
        [pscustomobject]@{
            Name      = $Name
            Success   = $false
            Addresses = @()
            Error     = $_.Exception.Message
        }
    }
}
