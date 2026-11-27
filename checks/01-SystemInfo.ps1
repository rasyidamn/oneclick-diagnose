# =============================================================================
# Pengecekan #1 - Informasi dasar PC
# Hostname, user login, versi Windows, dan lama PC menyala (uptime).
# =============================================================================
@{
    Id            = 'SystemInfo'
    Name          = 'Informasi Dasar PC'
    TimeoutSec    = 15
    RequiresAdmin = $false

    Script = {
        param($Config)

        # Win32_OperatingSystem bisa dibaca user biasa (tidak perlu admin).
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop

        # DisplayVersion (mis. "23H2") dan UBR (nomor patch) ada di registry HKLM,
        # yang boleh DIBACA oleh user biasa.
        $cv = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
        $displayVersion = if ($cv -and $cv.PSObject.Properties['DisplayVersion']) { $cv.DisplayVersion }
                          elseif ($cv -and $cv.PSObject.Properties['ReleaseId']) { $cv.ReleaseId }
                          else { '' }
        $build = if ($cv -and $cv.PSObject.Properties['UBR']) { '{0}.{1}' -f $os.BuildNumber, $cv.UBR } else { [string]$os.BuildNumber }

        $uptime      = (Get-Date) - $os.LastBootUpTime
        $uptimeText  = '{0} hari {1} jam' -f $uptime.Days, $uptime.Hours
        $warnDays    = Get-ConfigNumber $Config.Thresholds.UptimeWarnDays 14
        $userName    = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name

        $data = [ordered]@{
            Hostname       = $env:COMPUTERNAME
            User           = $userName
            OS             = $os.Caption
            Versi          = $displayVersion
            Build          = $build
            Arsitektur     = $os.OSArchitecture
            JoinDomain     = [bool]$cs.PartOfDomain
            Domain         = $cs.Domain
            BootTerakhir   = $os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm')
            UptimeHari     = [math]::Round($uptime.TotalDays, 1)
        }

        $summary = 'PC {0}, {1} {2} (build {3}), menyala {4}.' -f `
            $env:COMPUTERNAME, $os.Caption, $displayVersion, $build, $uptimeText

        if ($uptime.TotalDays -gt $warnDays) {
            New-CheckResult -Status WARN `
                -Message "$summary PC sudah lama tidak di-restart (lebih dari $warnDays hari)." `
                -Advice 'Simpan pekerjaan Anda lalu pilih Start > Power > Restart (bukan Shut down). Restart sering menyelesaikan masalah lambat atau error.' `
                -Data $data -FixId 'RestartPC'
        }
        else {
            New-CheckResult -Status OK -Message $summary -Data $data
        }
    }
}
