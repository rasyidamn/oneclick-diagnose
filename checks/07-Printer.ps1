# =============================================================================
# Pengecekan #7 - Printer
# Service Print Spooler, daftar printer & statusnya, apakah printer jaringan
# bisa dihubungi, dokumen yang macet di antrian, dan printer default.
# =============================================================================
@{
    Id            = 'Printer'
    Name          = 'Printer'
    TimeoutSec    = 30
    RequiresAdmin = $false

    Script = {
        param($Config)

        $timeoutMs = [int](Get-ConfigNumber $Config.Thresholds.PingTimeoutMs 1000)
        $data = [ordered]@{}

        # --- 1. Service Print Spooler ----------------------------------------
        # Membaca status service boleh untuk user biasa; MENYALAKAN-nya perlu admin.
        $svc = Get-Service -Name Spooler -ErrorAction Stop
        $data.Spooler = '{0} (startup: {1})' -f $svc.Status, $svc.StartType
        if ($svc.Status -ne 'Running') {
            return New-CheckResult -Status FAIL `
                -Message 'Layanan printer Windows (Print Spooler) tidak berjalan, sehingga PC tidak bisa mencetak.' `
                -Advice 'Restart PC. Jika masih sama, hubungi IT (menyalakan layanan ini memerlukan hak admin).' `
                -Data $data -FixId 'RestartSpooler'
        }

        # --- 2. Daftar printer -----------------------------------------------
        # Printer "virtual" tidak mencetak ke kertas (PDF, XPS, OneNote, Fax).
        $virtualPattern = 'Print to PDF|XPS|OneNote|Fax|Send To|PDF'
        $virtualPorts   = @('PORTPROMPT:', 'nul:', 'SHRFAX:', 'FILE:')

        $printers = @(Get-Printer -ErrorAction Stop)
        $default  = Get-CimInstance -ClassName Win32_Printer -Filter 'Default=True' -ErrorAction SilentlyContinue |
            Select-Object -First 1 -ExpandProperty Name
        $data.PrinterDefault = if ($default) { $default } else { '(tidak ada)' }

        $ports = @{}
        foreach ($port in @(Get-PrinterPort -ErrorAction SilentlyContinue)) { $ports[$port.Name] = $port }

        $real = @()
        $virtual = @()
        foreach ($p in $printers) {
            $isVirtual = ($p.Name -match $virtualPattern) -or ($p.DriverName -match $virtualPattern) -or ($virtualPorts -contains $p.PortName)
            if ($isVirtual) { $virtual += $p.Name } else { $real += $p }
        }
        if ($virtual.Count) { $data.PrinterVirtual = $virtual -join ', ' }

        if ($real.Count -eq 0) {
            return New-CheckResult -Status OK `
                -Message 'Tidak ada printer fisik yang terpasang di PC ini (hanya printer virtual seperti PDF).' `
                -Advice 'Jika Anda perlu mencetak, hubungi IT untuk memasang printer.' `
                -Data $data
        }

        # --- 3. Periksa setiap printer fisik ---------------------------------
        $status   = 'OK'
        $problems = @()
        $advices  = @()
        $details  = @()
        $fixes    = @()

        foreach ($p in $real) {
            $isDefault = ($p.Name -eq $default)
            $label     = if ($isDefault) { "$($p.Name) (default)" } else { $p.Name }
            $state     = [string]$p.PrinterStatus
            $notes     = @("status $state")

            # Alamat printer: dari port TCP/IP, atau nama server untuk printer sharing \\server\printer
            $hostAddr = $null
            if ($ports.ContainsKey([string]$p.PortName) -and $ports[[string]$p.PortName].PSObject.Properties['PrinterHostAddress']) {
                $hostAddr = [string]$ports[[string]$p.PortName].PrinterHostAddress
            }
            if (-not $hostAddr -and $p.Type -eq 'Connection' -and $p.ComputerName) { $hostAddr = [string]$p.ComputerName }

            $unreachable = $false
            if ($hostAddr) {
                $ping = Invoke-DiagPing -Target $hostAddr -Count 1 -TimeoutMs $timeoutMs
                $notes += $(if ($ping.Success) { "$hostAddr menjawab ($($ping.RoundtripMs) ms)" } else { "$hostAddr TIDAK menjawab" })
                $unreachable = -not $ping.Success
            }

            if ($unreachable -or $state -notin @('Normal', 'Printing', 'Processing', 'Busy', 'WarmingUp', 'PowerSave', 'Waiting')) {
                $status = 'WARN'
                $problems += "Printer '$label' tidak siap ($(if ($unreachable) { 'tidak dapat dihubungi' } else { $state }))."
                $advices  += 'Pastikan printer menyala, tidak kehabisan kertas/tinta, dan tersambung ke jaringan. Jika printer dipakai bersama, tanyakan rekan apakah mereka bisa mencetak.'
            }

            # Dokumen macet: berstatus error/blocked, atau sudah lebih dari 30 menit di antrian.
            $jobs = @(Get-PrintJob -PrinterObject $p -ErrorAction SilentlyContinue)
            if ($jobs.Count -gt 0) {
                $stuck = @($jobs | Where-Object {
                    ([string]$_.JobStatus -match 'Error|Blocked|Offline|PaperOut|UserIntervention') -or
                    ($_.SubmittedTime -and $_.SubmittedTime -lt (Get-Date).AddMinutes(-30))
                })
                $notes += "$($jobs.Count) dokumen di antrian"
                if ($stuck.Count -gt 0) {
                    $status = 'WARN'
                    $problems += "Ada $($stuck.Count) dokumen macet di antrian printer '$($p.Name)'."
                    $advices  += 'Buka Settings > Bluetooth & devices (atau Devices) > Printers & scanners > pilih printer > Open print queue, batalkan dokumen yang macet, lalu cetak ulang.'
                    $fixes    += 'ClearPrintQueue'
                }
            }

            $details += '{0}: {1}' -f $label, ($notes -join ', ')
        }
        $data.Printer = $details

        # --- 4. Printer default virtual padahal ada printer fisik -------------
        if ($default -and ($virtual -contains $default)) {
            $status = 'WARN'
            $problems += "Printer default adalah '$default', jadi dokumen tidak keluar di kertas jika Anda langsung menekan Print."
            $advices  += 'Saat mencetak, pilih printer kantor di kotak dialog Print, atau minta IT mengatur printer default.'
        }

        $summary = 'Print Spooler berjalan; {0} printer fisik terpasang (default: {1}).' -f $real.Count, $data.PrinterDefault
        if ($status -eq 'OK') {
            return New-CheckResult -Status OK -Message $summary -Data $data
        }
        New-CheckResult -Status $status `
            -Message ("{0} {1}" -f $summary, ($problems -join ' ')) `
            -Advice (($advices | Select-Object -Unique) -join ' ') `
            -Data $data -FixId ($fixes | Select-Object -Unique)
    }
}
