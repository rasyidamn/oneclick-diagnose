# =============================================================================
# Pengecekan #10 - Kesehatan fisik disk
# Status kesehatan disk dari Windows (SMART), error disk/NTFS di Event Log, dan
# (jika dijalankan sebagai admin) suhu serta tingkat keausan SSD.
# =============================================================================
@{
    Id            = 'DiskHealth'
    Name          = 'Kesehatan Disk'
    TimeoutSec    = 30
    RequiresAdmin = $false

    Script = {
        param($Config)

        $days    = [int](Get-ConfigNumber $Config.Thresholds.EventLookbackDays 7)
        $isAdmin = Test-IsAdmin
        $data    = [ordered]@{}

        $disks = @(Get-PhysicalDisk -ErrorAction Stop)
        $diskInfo = @()
        $bad = @()
        $warn = @()

        foreach ($d in $disks) {
            $line = '{0} ({1}, {2:N0} GB): {3}' -f $d.FriendlyName, $d.MediaType, ($d.Size / 1GB), $d.HealthStatus

            # Suhu & keausan hanya bisa dibaca admin; user biasa cukup HealthStatus.
            if ($isAdmin) {
                try {
                    $rc = $d | Get-StorageReliabilityCounter -ErrorAction Stop
                    if ($rc.Temperature) { $line += ", suhu $($rc.Temperature) C" }
                    if ($null -ne $rc.Wear) {
                        $line += ", aus $($rc.Wear)%"
                        if ($rc.Wear -ge 90) { $warn += "SSD '$($d.FriendlyName)' sudah aus $($rc.Wear)%." }
                    }
                }
                catch { }
            }
            $diskInfo += $line

            switch ([string]$d.HealthStatus) {
                'Healthy'   { }
                'Warning'   { $warn += "Disk '$($d.FriendlyName)' menunjukkan tanda-tanda bermasalah." }
                default     { $bad  += "Disk '$($d.FriendlyName)' berstatus $($d.HealthStatus)." }
            }
        }
        $data.Disk = $diskInfo
        if (-not $isAdmin) { $data.Catatan = 'Suhu dan keausan SSD hanya terlihat jika dijalankan sebagai admin.' }

        # Error disk di System log: sumber 'disk', 'Ntfs', controller storage.
        # Level 1 = Critical, 2 = Error, 3 = Warning. Membaca System log boleh untuk user biasa.
        $events = @(Get-WinEvent -FilterHashtable @{
                LogName      = 'System'
                ProviderName = 'disk', 'Ntfs', 'Microsoft-Windows-Ntfs', 'volmgr', 'stornvme', 'storahci', 'iaStorA', 'iaStorAC'
                Level        = 1, 2, 3
                StartTime    = (Get-Date).AddDays(-$days)
            } -ErrorAction SilentlyContinue)
        $data["EventDisk$($days)Hari"] = $events.Count
        if ($events.Count -gt 0) {
            $data.ContohEvent = @($events | Select-Object -First 5 | ForEach-Object {
                    '{0:yyyy-MM-dd HH:mm} {1} id {2}' -f $_.TimeCreated, $_.ProviderName, $_.Id
                })
            $warn += "Ada $($events.Count) catatan error/peringatan disk dalam $days hari terakhir."
        }

        $backupAdvice = 'Segera backup data penting ke drive jaringan atau OneDrive, lalu hubungi IT agar disk diperiksa.'
        if ($bad.Count -gt 0) {
            return New-CheckResult -Status FAIL -Message (($bad + $warn) -join ' ') -Advice $backupAdvice -Data $data
        }
        if ($warn.Count -gt 0) {
            return New-CheckResult -Status WARN -Message ($warn -join ' ') `
                -Advice ('Untuk berjaga-jaga, backup data penting. Laporkan ke IT agar disk diperiksa lebih lanjut.') -Data $data
        }
        New-CheckResult -Status OK -Message ("{0} disk terpasang, semuanya sehat; tidak ada error disk dalam $days hari terakhir." -f $disks.Count) -Data $data
    }
}
