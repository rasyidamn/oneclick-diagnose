# =============================================================================
# Pengecekan #3 - Konektivitas
# Ping gateway & file server, resolve nama domain (DNS kantor), ping & resolve
# internet. Hasilnya dinilai BERSAMA-SAMA agar pesan ke user menunjuk ke akar
# masalah (mis. "tidak di jaringan kantor"), bukan daftar 5 kegagalan.
# =============================================================================
@{
    Id            = 'Connectivity'
    Name          = 'Konektivitas (Server Kantor & Internet)'
    TimeoutSec    = 45     # kasus terburuk: semua host tidak menjawab, masing-masing menunggu timeout
    RequiresAdmin = $false

    Script = {
        param($Config)

        $timeoutMs = [int](Get-ConfigNumber $Config.Thresholds.PingTimeoutMs 1000)
        $count     = [int](Get-ConfigNumber $Config.Thresholds.PingCount 2)
        $data      = [ordered]@{}

        function Format-Ping($r) {
            if ($r.Success) { return "OK ($($r.RoundtripMs) ms)" }
            $why = if ($r.Error) { $r.Error } elseif ($r.Status) { $r.Status } else { 'tidak ada balasan' }
            return "GAGAL ($why)"
        }
        function Format-Resolve($r) {
            if ($r.Success) {
                $shown = @($r.Addresses | Select-Object -First 3) -join ', '
                if ($r.Addresses.Count -gt 3) { $shown += " (+$($r.Addresses.Count - 3) lainnya)" }
                return "OK -> $shown"
            }
            return "GAGAL ($($r.Error))"
        }

        # --- 1. Gateway: pakai gateway yang SEDANG dipakai PC; jika tidak ada, dari config
        $gw = $null
        $pcGateways = @(Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True' -ErrorAction SilentlyContinue |
            ForEach-Object { Select-DiagIPv4 $_.DefaultIPGateway })
        if ($pcGateways.Count -gt 0) { $gwTarget = $pcGateways[0] }
        else { $gwTarget = @(@($Config.Gateway) | Where-Object { Test-ConfigValue $_ }) | Select-Object -First 1 }
        if ($gwTarget) {
            $gw = Invoke-DiagPing -Target $gwTarget -Count $count -TimeoutMs $timeoutMs
            $data["Ping gateway $gwTarget"] = Format-Ping $gw
        }

        # --- 2. File server
        $fs = $null
        if (Test-ConfigValue $Config.FileServer) {
            $fs = Invoke-DiagPing -Target ([string]$Config.FileServer) -Count $count -TimeoutMs $timeoutMs
            $data["Ping file server $($Config.FileServer)"] = Format-Ping $fs
        }
        else { $data['Ping file server'] = 'dilewati (FileServer belum diisi di config.json)' }

        # --- 3. Nama domain lewat DNS kantor
        $dom = $null
        if (Test-ConfigValue $Config.Domain) {
            $dom = Invoke-DiagResolve -Name ([string]$Config.Domain)
            $data["Resolve domain $($Config.Domain)"] = Format-Resolve $dom
        }
        else { $data['Resolve domain'] = 'dilewati (Domain belum diisi di config.json)' }

        # --- 4. Internet: cukup SATU host yang berhasil
        $inetPing = @()
        foreach ($h in @($Config.InternetHosts.Ping | Where-Object { Test-ConfigValue $_ })) {
            $r = Invoke-DiagPing -Target ([string]$h) -Count $count -TimeoutMs $timeoutMs
            $data["Ping internet $h"] = Format-Ping $r
            $inetPing += $r
            if ($r.Success) { break }
        }
        $inetDns = @()
        foreach ($h in @($Config.InternetHosts.Resolve | Where-Object { Test-ConfigValue $_ })) {
            $r = Invoke-DiagResolve -Name ([string]$h)
            $data["Resolve internet $h"] = Format-Resolve $r
            $inetDns += $r
            if ($r.Success) { break }
        }

        # Penanda "berada di jaringan kantor" = file server & domain, BUKAN gateway:
        # gateway hotspot/Wi-Fi rumah pun membalas ping.
        $office = @(@($fs, $dom) | Where-Object { $null -ne $_ })
        $tested = @(@($gw, $fs, $dom) | Where-Object { $null -ne $_ }).Count + $inetPing.Count + $inetDns.Count
        if ($tested -eq 0) {
            return New-CheckResult -Status SKIP `
                -Message 'Dilewati: alamat server dan host internet belum diisi di config.json.' `
                -Data $data
        }

        $officeAllFail = ($office.Count -gt 0) -and (@($office | Where-Object Success).Count -eq 0)
        $pingOk = ($inetPing.Count -gt 0) -and (@($inetPing | Where-Object Success).Count -gt 0)
        $dnsOk  = ($inetDns.Count  -gt 0) -and (@($inetDns  | Where-Object Success).Count -gt 0)
        $internetTested = ($inetPing.Count + $inetDns.Count) -gt 0
        $internetAny = $pingOk -or $dnsOk

        # --- Penilaian: dari akar masalah yang paling besar ----------------------
        if ($officeAllFail -and $internetTested -and -not $internetAny) {
            return New-CheckResult -Status FAIL `
                -Message 'PC tidak dapat menjangkau server kantor maupun internet.' `
                -Advice 'Periksa kabel LAN atau sambungan Wi-Fi, lalu restart PC. Jika masih sama, hubungi IT.' `
                -Data $data
        }
        if ($officeAllFail -and $internetAny) {
            return New-CheckResult -Status WARN `
                -Message 'Server kantor tidak dapat dijangkau, tetapi internet bisa. Kemungkinan PC tidak sedang tersambung ke jaringan kantor.' `
                -Advice 'Jika Anda di kantor, sambungkan ke Wi-Fi/LAN kantor (bukan Wi-Fi tamu atau hotspot HP) lalu jalankan ulang. Jika Anda di luar kantor, ini normal.' `
                -Data $data
        }

        # Beberapa masalah bisa terjadi bersamaan; status akhir = yang terburuk.
        # (Sengaja tidak memakai fungsi pembantu: fungsi punya scope sendiri dan
        # tidak bisa langsung mengubah $status di sini.)
        $status   = 'OK'
        $problems = @()
        $advices  = @()
        $fixes    = @()
        $rank     = @{ OK = 0; WARN = 1; FAIL = 2 }

        if ($fs -and -not $fs.Success) {
            if ($rank['FAIL'] -gt $rank[$status]) { $status = 'FAIL' }
            $problems += "File server ($($Config.FileServer)) tidak dapat dihubungi, sehingga shared folder kemungkinan tidak bisa dibuka."
            $advices  += 'Coba lagi beberapa menit kemudian. Jika rekan lain juga mengalami hal yang sama, kemungkinan server bermasalah; hubungi IT.'
        }
        if ($dom -and -not $dom.Success) {
            if ($rank['FAIL'] -gt $rank[$status]) { $status = 'FAIL' }
            $problems += "Nama domain kantor ($($Config.Domain)) tidak dapat ditemukan lewat DNS. Login, shared folder, dan printer jaringan bisa bermasalah."
            $advices  += 'Laporkan ke IT bahwa DNS kantor tidak menjawab.'
            $fixes    += 'FlushDns'
        }
        if ($internetTested) {
            if (-not $internetAny) {
                if ($rank['FAIL'] -gt $rank[$status]) { $status = 'FAIL' }
                $problems += 'Internet tidak dapat diakses.'
                $advices  += 'Coba buka beberapa situs. Jika tetap tidak bisa, hubungi IT.'
            }
            elseif ($pingOk -and $inetDns.Count -gt 0 -and -not $dnsOk) {
                if ($rank['FAIL'] -gt $rank[$status]) { $status = 'FAIL' }
                $problems += 'Internet tersambung tetapi nama situs tidak dapat diterjemahkan (masalah DNS), sehingga situs web tidak bisa dibuka.'
                $advices  += 'Hubungi IT.'
                $fixes    += 'FlushDns'
            }
            elseif ($dnsOk -and $inetPing.Count -gt 0 -and -not $pingOk) {
                if ($rank['WARN'] -gt $rank[$status]) { $status = 'WARN' }
                $problems += 'Ping ke internet tidak dijawab, padahal nama situs bisa diterjemahkan. Internet mungkin lambat atau terbatas.'
                $advices  += 'Jika internet terasa normal, abaikan. Jika lambat atau putus-putus, laporkan ke IT.'
            }
        }
        if ($gw -and -not $gw.Success -and $status -eq 'OK') {
            # Banyak router/firewall memang tidak membalas ping. Jika yang lain lancar, bukan masalah.
            $data['Catatan'] = 'Gateway tidak membalas ping, tetapi server dan internet dapat dijangkau (kemungkinan ping memang diblokir). Tidak perlu tindakan.'
        }

        if ($status -eq 'OK') {
            return New-CheckResult -Status OK -Message 'Server kantor dan internet dapat dijangkau dengan baik.' -Data $data
        }
        New-CheckResult -Status $status `
            -Message ($problems -join ' ') `
            -Advice (($advices | Select-Object -Unique) -join ' ') `
            -Data $data -FixId ($fixes | Select-Object -Unique)
    }
}
