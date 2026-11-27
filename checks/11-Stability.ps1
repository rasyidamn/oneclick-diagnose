# =============================================================================
# Pengecekan #11 - Stabilitas & memori
# Mati mendadak / blue screen dalam N hari terakhir (Event Log) dan pemakaian
# RAM saat ini beserta aplikasi yang paling banyak memakainya.
# =============================================================================
@{
    Id            = 'Stability'
    Name          = 'Stabilitas & Memori (RAM)'
    TimeoutSec    = 30
    RequiresAdmin = $false

    Script = {
        param($Config)

        $days      = [int](Get-ConfigNumber $Config.Thresholds.EventLookbackDays 7)
        $crashWarn = [int](Get-ConfigNumber $Config.Thresholds.CrashWarnCount 1)
        $crashFail = [int](Get-ConfigNumber $Config.Thresholds.CrashFailCount 3)
        $ramWarn   = Get-ConfigNumber $Config.Thresholds.RamWarnPct 90
        $data      = [ordered]@{}

        # --- 1. Crash / mati mendadak -----------------------------------------
        # 41   Kernel-Power : PC mati tanpa shutdown normal (listrik, tombol power ditahan, hang)
        # 6008 EventLog     : shutdown sebelumnya tidak normal
        # 1001 BugCheck     : blue screen (BSOD)
        # Satu kejadian sering tercatat sebagai 41 DAN 6008, jadi dihitung per waktu (selisih < 10 menit = 1 kejadian).
        $events = @(Get-WinEvent -FilterHashtable @{
                LogName   = 'System'
                Id        = 41, 1001, 6008
                StartTime = (Get-Date).AddDays(-$days)
            } -ErrorAction SilentlyContinue |
            Where-Object { $_.Id -ne 1001 -or $_.ProviderName -match 'BugCheck|WER-SystemErrorReporting' } |
            Sort-Object TimeCreated)

        $incidents = @()
        foreach ($e in $events) {
            $lastInc = if ($incidents.Count) { $incidents[-1] } else { $null }
            if ($lastInc -and ($e.TimeCreated - $lastInc.Time).TotalMinutes -lt 10) {
                if ($e.Id -eq 1001) { $lastInc.Bsod = $true }
                continue
            }
            $incidents += [pscustomobject]@{ Time = $e.TimeCreated; Bsod = ($e.Id -eq 1001) }
        }
        $bsodCount = @($incidents | Where-Object Bsod).Count
        $data["MatiMendadak$($days)Hari"] = $incidents.Count
        $data.BlueScreen = $bsodCount
        if ($incidents.Count) {
            $data.Waktu = @($incidents | ForEach-Object { '{0:yyyy-MM-dd HH:mm}{1}' -f $_.Time, $(if ($_.Bsod) { ' (blue screen)' } else { '' }) })
        }

        # --- 2. RAM -----------------------------------------------------------
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        $totalGB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
        $freeGB  = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
        $usedPct = [math]::Round((1 - $os.FreePhysicalMemory / $os.TotalVisibleMemorySize) * 100, 0)
        $data.RAM = "$usedPct% terpakai ($freeGB GB bebas dari $totalGB GB)"
        $data.AplikasiTerbesar = @(Get-Process -ErrorAction SilentlyContinue |
            Group-Object ProcessName |
            ForEach-Object { [pscustomobject]@{ Name = $_.Name; MB = [math]::Round(($_.Group | Measure-Object WorkingSet64 -Sum).Sum / 1MB) } } |
            Sort-Object MB -Descending | Select-Object -First 5 |
            ForEach-Object { "$($_.Name) ($($_.MB) MB)" })

        # --- 3. Penilaian -----------------------------------------------------
        $status = 'OK'
        $msgs = @()
        $advices = @()
        $fixes = @()

        if ($incidents.Count -ge $crashFail) {
            $status = 'FAIL'
            $msgs += "PC mati mendadak $($incidents.Count) kali dalam $days hari terakhir$(if ($bsodCount) { " ($bsodCount di antaranya blue screen)" })."
            $advices += 'Simpan pekerjaan secara berkala dan hubungi IT agar PC diperiksa (bisa karena driver, RAM, disk, atau listrik).'
        }
        elseif ($incidents.Count -ge $crashWarn) {
            $status = 'WARN'
            $msgs += "PC tercatat mati mendadak $($incidents.Count) kali dalam $days hari terakhir$(if ($bsodCount) { " ($bsodCount di antaranya blue screen)" })."
            $advices += 'Jika Anda tidak sengaja mematikan PC (mis. menahan tombol power atau listrik padam), abaikan. Jika PC mati sendiri, laporkan ke IT.'
        }

        if ($usedPct -ge $ramWarn) {
            if ($status -eq 'OK') { $status = 'WARN' }
            $msgs += "Memori (RAM) hampir penuh: $usedPct% terpakai."
            $advices += 'Tutup aplikasi atau tab browser yang tidak dipakai. Jika PC tetap lambat, restart PC.'
            $fixes += 'RestartPC'
        }

        if ($status -eq 'OK') {
            return New-CheckResult -Status OK `
                -Message "Tidak ada mati mendadak dalam $days hari terakhir; RAM $usedPct% terpakai ($freeGB GB bebas dari $totalGB GB)." `
                -Data $data
        }
        New-CheckResult -Status $status -Message ($msgs -join ' ') -Advice ($advices -join ' ') -Data $data -FixId $fixes
    }
}
