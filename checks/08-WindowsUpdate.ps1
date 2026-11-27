# =============================================================================
# Pengecekan #8 - Windows Update
# Kapan update Windows terakhir terpasang, dan apakah PC menunggu restart untuk
# menyelesaikan update. Hanya MEMBACA riwayat lokal; tidak mengunduh apa pun.
# =============================================================================
@{
    Id            = 'WindowsUpdate'
    Name          = 'Windows Update'
    TimeoutSec    = 30
    RequiresAdmin = $false

    Script = {
        param($Config)

        $warnDays = Get-ConfigNumber $Config.Thresholds.UpdateWarnDays 45
        $failDays = Get-ConfigNumber $Config.Thresholds.UpdateFailDays 90
        $idCulture = [System.Globalization.CultureInfo]::GetCultureInfo('id-ID')
        $data = [ordered]@{}

        # Yang dihitung hanya patch Windows: entri yang punya nomor KB. Riwayat Windows
        # Update juga berisi update aplikasi/driver (mis. "Windows Subsystem for Linux")
        # yang tidak punya KB. Lalu update "bukan patch" disaring berdasarkan nomor KB
        # (judul update mengikuti bahasa Windows, nomor KB tidak):
        #   KB890830 = Malicious Software Removal Tool (bulanan)
        #   KB2267602 / KB915597 = definisi Microsoft Defender
        #   KB4052623 = platform Microsoft Defender
        $ignoreKb = 'KB890830|KB2267602|KB915597|KB4052623'

        $candidates = @()

        # Sumber 1: riwayat Windows Update (COM). Lebih lengkap, bisa tanpa admin.
        try {
            $session  = New-Object -ComObject Microsoft.Update.Session
            $searcher = $session.CreateUpdateSearcher()
            $total    = $searcher.GetTotalHistoryCount()
            if ($total -gt 0) {
                # Operation 1 = install; ResultCode 2 = berhasil, 3 = berhasil dengan error
                $history = $searcher.QueryHistory(0, [Math]::Min($total, 200))
                foreach ($h in $history) {
                    if ($h.Operation -eq 1 -and $h.ResultCode -in 2, 3 -and $h.Title -match 'KB\d{6,8}' -and $h.Title -notmatch $ignoreKb) {
                        $candidates += [pscustomobject]@{ Date = $h.Date.ToLocalTime(); Title = [string]$h.Title }
                    }
                }
            }
        }
        catch {
            $data.CatatanCOM = 'Riwayat Windows Update tidak dapat dibaca: ' + $_.Exception.Message
        }

        # Sumber 2: Get-HotFix (Win32_QuickFixEngineering) sebagai cadangan.
        try {
            foreach ($hf in @(Get-HotFix -ErrorAction Stop | Where-Object { $_.InstalledOn })) {
                $candidates += [pscustomobject]@{ Date = [datetime]$hf.InstalledOn; Title = [string]$hf.HotFixID }
            }
        }
        catch { }

        # Pending reboot: kunci registry ini hanya ada jika Windows menunggu restart.
        $rebootKeys = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
        )
        $pendingReboot = @($rebootKeys | Where-Object { Test-Path -LiteralPath $_ }).Count -gt 0
        $data.MenungguRestart = $pendingReboot

        if ($candidates.Count -eq 0) {
            return New-CheckResult -Status WARN `
                -Message 'Riwayat update Windows tidak ditemukan, sehingga tidak diketahui kapan PC terakhir di-update.' `
                -Advice 'Laporkan ke IT.' -Data $data -FixId 'OpenWindowsUpdate'
        }

        $last = $candidates | Sort-Object Date -Descending | Select-Object -First 1
        $age  = [math]::Floor(((Get-Date) - $last.Date).TotalDays)
        $data.UpdateTerakhir = $last.Date.ToString('dd MMMM yyyy', $idCulture)
        $data.JudulUpdate    = $last.Title
        $data.UmurHari       = $age

        $status = 'OK'
        $msgs = @("Update Windows terakhir terpasang $($data.UpdateTerakhir) ($age hari lalu).")
        $advices = @()
        $fixes = @()

        if ($age -gt $failDays) {
            $status = 'FAIL'
            $msgs += "PC sudah lebih dari $failDays hari tidak menerima update keamanan."
            $advices += 'Hubungi IT agar PC ini diperiksa; kemungkinan Windows Update bermasalah.'
            $fixes += 'OpenWindowsUpdate'
        }
        elseif ($age -gt $warnDays) {
            $status = 'WARN'
            $msgs += "Sudah lebih dari $warnDays hari tanpa update."
            $advices += 'Buka Windows Update dan pasang update yang tersedia, atau hubungi IT.'
            $fixes += 'OpenWindowsUpdate'
        }

        if ($pendingReboot) {
            if ($status -eq 'OK') { $status = 'WARN' }
            $msgs += 'Windows menunggu restart untuk menyelesaikan pemasangan update.'
            $advices += 'Simpan pekerjaan Anda, lalu restart PC.'
            $fixes += 'RestartPC'
        }

        New-CheckResult -Status $status -Message ($msgs -join ' ') -Advice ($advices -join ' ') -Data $data -FixId $fixes
    }
}
