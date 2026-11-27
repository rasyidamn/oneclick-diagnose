# =============================================================================
# Pengecekan #13 - Performa PC ("PC saya lambat")
# CPU dan proses terberat, kesibukan disk, jumlah aplikasi yang ikut berjalan
# saat startup, dan aplikasi yang sering crash.
#
# Kenapa WMI (Win32_PerfFormattedData_*) dan bukan Get-Counter? Nama counter
# Get-Counter ("\Processor(_Total)\% Processor Time") MENGIKUTI BAHASA Windows,
# sehingga gagal di Windows berbahasa lain. Nama kelas WMI selalu sama.
# =============================================================================
@{
    Id            = 'Performance'
    Name          = 'Performa PC'
    TimeoutSec    = 45
    RequiresAdmin = $false

    Script = {
        param($Config)

        $cpuWarn     = Get-ConfigNumber $Config.Thresholds.CpuWarnPct 85
        $diskWarn    = Get-ConfigNumber $Config.Thresholds.DiskBusyWarnPct 90
        $startupWarn = Get-ConfigNumber $Config.Thresholds.StartupWarnCount 15
        $crashWarn   = Get-ConfigNumber $Config.Thresholds.AppCrashWarnCount 3
        $days        = [int](Get-ConfigNumber $Config.Thresholds.EventLookbackDays 7)
        $cores       = [Environment]::ProcessorCount
        $data        = [ordered]@{}

        # --- 1. CPU & disk: 3 sampel berjarak 1 detik, lalu dirata-rata ----------
        # (Satu sampel bisa menipu: CPU sering melonjak sesaat.)
        $cpuSamples = @()
        $diskSamples = @()
        for ($i = 0; $i -lt 3; $i++) {
            if ($i -gt 0) { Start-Sleep -Seconds 1 }
            $cpu = Get-CimInstance -ClassName Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -ErrorAction SilentlyContinue
            if ($cpu) { $cpuSamples += [double]$cpu.PercentProcessorTime }
            $disk = Get-CimInstance -ClassName Win32_PerfFormattedData_PerfDisk_PhysicalDisk -Filter "Name='_Total'" -ErrorAction SilentlyContinue
            if ($disk) { $diskSamples += (100 - [double]$disk.PercentIdleTime) }
        }
        if ($cpuSamples.Count -eq 0) {
            # Cadangan jika kelas performa tidak tersedia.
            $cpuSamples = @(Get-CimInstance -ClassName Win32_Processor -ErrorAction SilentlyContinue | ForEach-Object { [double]$_.LoadPercentage })
        }
        $cpuAvg  = if ($cpuSamples.Count) { [math]::Round(($cpuSamples | Measure-Object -Average).Average) } else { $null }
        $diskAvg = if ($diskSamples.Count) { [math]::Round([math]::Max(0, ($diskSamples | Measure-Object -Average).Average)) } else { $null }
        $data.CPU = if ($null -ne $cpuAvg) { "$cpuAvg% (rata-rata 3 detik, $cores prosesor logis)" } else { 'tidak terbaca' }
        $data.DiskSibuk = if ($null -ne $diskAvg) { "$diskAvg%" } else { 'tidak terbaca' }

        # Proses paling berat, dijumlah per aplikasi (chrome punya banyak proses "chrome#1", "chrome#2", ...).
        # Persen dibagi jumlah prosesor agar maksimal 100%.
        $data.ProsesCPUTerberat = @(Get-CimInstance -ClassName Win32_PerfFormattedData_PerfProc_Process -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notin @('_Total', 'Idle') -and $_.PercentProcessorTime -gt 0 } |
            Group-Object { $_.Name -replace '#\d+$', '' } |
            ForEach-Object { [pscustomobject]@{ Name = $_.Name; Pct = ($_.Group | Measure-Object PercentProcessorTime -Sum).Sum / $cores } } |
            Where-Object { $_.Pct -ge 1 } |
            Sort-Object Pct -Descending | Select-Object -First 5 |
            ForEach-Object { '{0} ({1}%)' -f $_.Name, [math]::Round($_.Pct) })

        # --- 2. Aplikasi startup ----------------------------------------------
        # Sumber: Run keys (HKCU/HKLM, 32 & 64-bit) dan folder Startup.
        # Status aktif/nonaktif disimpan Windows di ...\Explorer\StartupApproved\*:
        # byte pertama 2 atau 6 = aktif; nilai lain = dimatikan user lewat Task Manager.
        function Get-ApprovedMap([string]$Path) {
            $map = @{}
            $p = Get-ItemProperty -Path $Path -ErrorAction SilentlyContinue
            if ($p) {
                foreach ($prop in $p.PSObject.Properties) {
                    if ($prop.Name -like 'PS*' -or $prop.Value -isnot [byte[]]) { continue }
                    $map[$prop.Name] = ($prop.Value[0] -in @(2, 6))
                }
            }
            return $map
        }
        $approvedRun = @{}
        foreach ($k in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run',
                         'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run',
                         'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32')) {
            $m = Get-ApprovedMap $k
            foreach ($n in $m.Keys) { $approvedRun[$n] = $m[$n] }
        }
        $approvedFolder = @{}
        foreach ($k in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder',
                         'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder')) {
            $m = Get-ApprovedMap $k
            foreach ($n in $m.Keys) { $approvedFolder[$n] = $m[$n] }
        }

        $startup = @()
        foreach ($k in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
                         'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run',
                         'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run')) {
            $p = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue
            if (-not $p) { continue }
            foreach ($prop in $p.PSObject.Properties) {
                if ($prop.Name -like 'PS*') { continue }
                $enabled = if ($approvedRun.ContainsKey($prop.Name)) { $approvedRun[$prop.Name] } else { $true }
                $startup += [pscustomobject]@{ Name = $prop.Name; Enabled = $enabled }
            }
        }
        foreach ($folder in @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup'))) {
            if (-not $folder -or -not (Test-Path -LiteralPath $folder)) { continue }
            foreach ($f in @(Get-ChildItem -LiteralPath $folder -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' })) {
                $enabled = if ($approvedFolder.ContainsKey($f.Name)) { $approvedFolder[$f.Name] } else { $true }
                $startup += [pscustomobject]@{ Name = $f.BaseName; Enabled = $enabled }
            }
        }
        # Nama "GoogleChromeAutoLaunch_954B..." dirapikan agar mudah dibaca.
        $activeStartup = @($startup | Where-Object Enabled | ForEach-Object { $_.Name -replace '_[0-9A-F]{16,}$', '' } | Sort-Object -Unique)
        $data.StartupAktif = $activeStartup.Count
        $data.DaftarStartup = $activeStartup
        $data.StartupDimatikan = @($startup | Where-Object { -not $_.Enabled }).Count

        # --- 3. Aplikasi yang crash -------------------------------------------
        $crashes = @(Get-WinEvent -FilterHashtable @{
                LogName      = 'Application'
                ProviderName = 'Application Error'
                Id           = 1000
                StartTime    = (Get-Date).AddDays(-$days)
            } -ErrorAction SilentlyContinue |
            ForEach-Object { [string]$_.Properties[0].Value } |
            Group-Object | Sort-Object Count -Descending)
        if ($crashes.Count) {
            $data["Crash$($days)Hari"] = @($crashes | Select-Object -First 5 | ForEach-Object { "$($_.Name) ($($_.Count)x)" })
        }
        $frequent = @($crashes | Where-Object { $_.Count -ge $crashWarn })

        # --- 4. Penilaian -----------------------------------------------------
        $msgs = @()
        $advices = @()
        $fixes = @()

        if ($null -ne $cpuAvg -and $cpuAvg -ge $cpuWarn) {
            $top = if ($data.ProsesCPUTerberat.Count) { " Paling berat: $($data.ProsesCPUTerberat[0])." } else { '' }
            $msgs += "Prosesor (CPU) sangat sibuk: $cpuAvg%.$top"
            $advices += 'Tutup aplikasi yang tidak dipakai. Jika tetap tinggi padahal tidak ada aplikasi berat yang dibuka, restart PC atau laporkan ke IT.'
            $fixes += 'RestartPC'
        }
        if ($null -ne $diskAvg -and $diskAvg -ge $diskWarn) {
            $msgs += "Disk sangat sibuk ($diskAvg%), sehingga PC terasa lambat saat membuka aplikasi atau file."
            $advices += 'Tunggu beberapa menit (mis. setelah PC baru menyala atau saat update berjalan). Jika sering terjadi, laporkan ke IT; PC dengan hard disk (HDD) biasanya membaik setelah diganti SSD.'
            $fixes += 'RestartPC'
        }
        if ($activeStartup.Count -ge $startupWarn) {
            $msgs += "Ada $($activeStartup.Count) aplikasi yang ikut berjalan saat PC menyala, sehingga PC lambat setelah login."
            $advices += 'Matikan aplikasi startup yang tidak diperlukan lewat Settings > Apps > Startup.'
            $fixes += 'OpenStartupApps'
        }
        if ($frequent.Count) {
            $msgs += 'Aplikasi sering crash: ' + (($frequent | Select-Object -First 3 | ForEach-Object { "$($_.Name) ($($_.Count)x dalam $days hari)" }) -join ', ') + '.'
            $advices += 'Simpan pekerjaan lebih sering. Laporkan nama aplikasinya ke IT agar bisa diperbaiki/diinstal ulang.'
        }

        if ($msgs.Count -eq 0) {
            return New-CheckResult -Status OK `
                -Message ("Performa normal: CPU {0}, disk sibuk {1}, {2} aplikasi startup aktif." -f `
                    $(if ($null -ne $cpuAvg) { "$cpuAvg%" } else { '-' }), $(if ($null -ne $diskAvg) { "$diskAvg%" } else { '-' }), $activeStartup.Count) `
                -Data $data
        }
        New-CheckResult -Status WARN -Message ($msgs -join ' ') -Advice (($advices | Select-Object -Unique) -join ' ') `
            -Data $data -FixId ($fixes | Select-Object -Unique)
    }
}
