# =============================================================================
# Pengecekan #6 - Sisa ruang disk sistem (biasanya C:)
# Ambang batas diambil dari config.json -> Thresholds.DiskWarnPct / DiskFailPct
# =============================================================================
@{
    Id            = 'DiskSpace'
    Name          = 'Ruang Penyimpanan Disk C:'
    TimeoutSec    = 15
    RequiresAdmin = $false

    Script = {
        param($Config)

        $warnPct = Get-ConfigNumber $Config.Thresholds.DiskWarnPct 15
        $failPct = Get-ConfigNumber $Config.Thresholds.DiskFailPct 5
        if ($failPct -gt $warnPct) { $failPct = $warnPct }   # jaga-jaga jika config tertukar

        $drive = if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' }
        $disk  = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='$drive'" -ErrorAction Stop

        if (-not $disk -or -not $disk.Size) {
            return New-CheckResult -Status FAIL `
                -Message "Informasi disk $drive tidak dapat dibaca." `
                -Advice 'Laporkan ke tim IT.' `
                -Data ([ordered]@{ Drive = $drive })
        }

        $freePct = [math]::Round(($disk.FreeSpace / $disk.Size) * 100, 1)
        $freeGB  = [math]::Round($disk.FreeSpace / 1GB, 1)
        $totalGB = [math]::Round($disk.Size / 1GB, 1)

        $data = [ordered]@{
            Drive       = $drive
            SisaGB      = $freeGB
            TotalGB     = $totalGB
            SisaPersen  = $freePct
            BatasWarn   = $warnPct
            BatasFail   = $failPct
        }
        $summary = "Sisa ruang disk $drive $freeGB GB dari $totalGB GB ($freePct%)."
        $cleanup = 'Kosongkan Recycle Bin, hapus file besar yang tidak diperlukan di folder Downloads/Desktop, atau pindahkan data ke drive jaringan.'

        if ($freePct -lt $failPct) {
            New-CheckResult -Status FAIL `
                -Message "$summary Disk hampir penuh; aplikasi dan Windows Update bisa gagal." `
                -Advice "$cleanup Segera hubungi tim IT jika tidak yakin file mana yang boleh dihapus." `
                -Data $data -FixId 'CleanTemp'
        }
        elseif ($freePct -lt $warnPct) {
            New-CheckResult -Status WARN `
                -Message "$summary Ruang disk mulai menipis." `
                -Advice $cleanup `
                -Data $data -FixId 'CleanTemp'
        }
        else {
            New-CheckResult -Status OK -Message $summary -Data $data
        }
    }
}
