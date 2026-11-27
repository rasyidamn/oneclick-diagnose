# =============================================================================
# Pengecekan #2 - Konfigurasi jaringan
# Adapter aktif, alamat IP (termasuk deteksi APIPA 169.254.x.x), gateway, DNS.
# Pengecekan ini hanya MEMBACA setting; tes "bisa dihubungi atau tidak" ada di
# 03-Connectivity.
# =============================================================================
@{
    Id            = 'Network'
    Name          = 'Koneksi Jaringan (IP, Gateway, DNS)'
    TimeoutSec    = 20
    RequiresAdmin = $false

    Script = {
        param($Config)

        # Adapter virtual (VMware, Hyper-V/WSL, VirtualBox, VPN TAP, Bluetooth) sering
        # berstatus "terhubung" tetapi bukan koneksi ke jaringan kantor.
        $virtualPattern = 'Hyper-V|VMware|VirtualBox|Virtual|TAP-|Loopback|Bluetooth|WAN Miniport|Npcap|vEthernet'

        # Win32_NetworkAdapter         = kartu jaringan (nama, status terhubung)
        # Win32_NetworkAdapterConfiguration = setting IP-nya; dihubungkan lewat Index.
        $adapters = @(Get-CimInstance -ClassName Win32_NetworkAdapter -Filter 'NetConnectionStatus=2' -ErrorAction Stop)
        $configs  = @(Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True' -ErrorAction Stop)

        $list = foreach ($a in $adapters) {
            $c = $configs | Where-Object { $_.Index -eq $a.Index } | Select-Object -First 1
            if (-not $c) { continue }
            $ipv4 = Select-DiagIPv4 $c.IPAddress
            if ($ipv4.Count -eq 0) { continue }

            [pscustomobject]@{
                Koneksi   = $a.NetConnectionID
                Adapter   = $a.Name
                IPv4      = $ipv4
                Gateway   = Select-DiagIPv4 $c.DefaultIPGateway
                DNS       = Select-DiagIPv4 $c.DNSServerSearchOrder
                DHCP      = [bool]$c.DHCPEnabled
                IsApipa   = (@($ipv4 | Where-Object { $_ -notlike '169.254.*' }).Count -eq 0)
                IsVirtual = ("$($a.Name) $($a.NetConnectionID)" -match $virtualPattern)
            }
        }
        $list     = @($list)
        $physical = @($list | Where-Object { -not $_.IsVirtual })
        $primary  = @($list | Where-Object { $_.Gateway.Count -gt 0 -and -not $_.IsApipa })

        $data = [ordered]@{}
        $data.AdapterTerhubung = @($list | ForEach-Object {
            '{0} ({1}) IP {2}{3}' -f $_.Koneksi, $_.Adapter, ($_.IPv4 -join ','), $(if ($_.IsVirtual) { ' [virtual]' } else { '' })
        })

        # --- Kasus fatal: tidak ada koneksi yang bisa dipakai -------------------
        if ($physical.Count -eq 0 -and $primary.Count -eq 0) {
            return New-CheckResult -Status FAIL `
                -Message 'PC tidak terhubung ke jaringan (kabel LAN tidak terpasang atau Wi-Fi tidak tersambung).' `
                -Advice 'Pastikan kabel LAN terpasang dengan benar atau sambungkan Wi-Fi ke jaringan kantor, lalu jalankan diagnosa ini lagi.' `
                -Data $data
        }

        if ($primary.Count -eq 0) {
            $apipa = @($physical | Where-Object IsApipa)
            if ($apipa.Count -gt 0) {
                $data.AdapterAPIPA = @($apipa | ForEach-Object { '{0}: {1}' -f $_.Koneksi, ($_.IPv4 -join ',') })
                return New-CheckResult -Status FAIL `
                    -Message 'PC tidak mendapat alamat IP dari jaringan kantor (alamat 169.254.x.x).' `
                    -Advice 'Cabut lalu pasang kembali kabel LAN (atau putus-sambung Wi-Fi), tunggu 1 menit, lalu jalankan ulang. Jika masih sama, hubungi IT: kemungkinan masalah DHCP atau port jaringan.' `
                    -Data $data -FixId 'RenewIp'
            }
            return New-CheckResult -Status FAIL `
                -Message 'PC terhubung ke jaringan tetapi tidak memiliki gateway, sehingga tidak dapat menjangkau server maupun internet.' `
                -Advice 'Hubungi IT. Jangan mengubah setting IP sendiri.' `
                -Data $data -FixId 'RenewIp'
        }

        # --- Koneksi utama ada: periksa kesesuaian dengan config ---------------
        $main = $primary[0]
        $data.KoneksiUtama = '{0} ({1})' -f $main.Koneksi, $main.Adapter
        $data.IPv4         = $main.IPv4 -join ', '
        $data.DHCP         = $main.DHCP
        $data.Gateway      = $main.Gateway -join ', '
        $data.DNS          = $main.DNS -join ', '
        if ($primary.Count -gt 1) {
            $data.KoneksiLainDenganGateway = @($primary | Select-Object -Skip 1 | ForEach-Object { $_.Koneksi })
        }

        $status = 'OK'
        $problems = @()
        $advices  = @()

        $expectedGw = @(@($Config.Gateway) | Where-Object { Test-ConfigValue $_ })
        if ($expectedGw.Count -gt 0) {
            $data.GatewayKantor = $expectedGw -join ', '
            $match = @($main.Gateway | Where-Object { $expectedGw -contains $_ })
            if ($match.Count -eq 0) {
                $status = 'WARN'
                $problems += "Gateway PC ($($main.Gateway -join ', ')) berbeda dengan gateway kantor ($($expectedGw -join ', ')); PC mungkin tersambung ke jaringan lain seperti Wi-Fi tamu atau hotspot HP."
                $advices  += 'Sambungkan ke Wi-Fi/LAN kantor. Jika Anda memang sedang di luar kantor, bagian ini bisa diabaikan.'
            }
        }
        else {
            $data.GatewayKantor = '(belum diisi di config.json)'
        }

        $gatewayMismatch = ($status -eq 'WARN')
        $expectedDns = @(@($Config.DnsServers) | Where-Object { Test-ConfigValue $_ })
        if ($expectedDns.Count -gt 0 -and $gatewayMismatch) {
            # Di jaringan lain (hotspot/rumah) DNS memang berbeda; tidak perlu pesan tambahan.
            $data.DNSKantor = $expectedDns -join ', '
        }
        elseif ($expectedDns.Count -gt 0) {
            $data.DNSKantor = $expectedDns -join ', '
            $foreign = @($main.DNS | Where-Object { $expectedDns -notcontains $_ })
            if ($main.DNS.Count -eq 0) {
                $status = 'WARN'
                $problems += 'PC tidak memiliki server DNS.'
                $advices  += 'Hubungi IT.'
            }
            elseif ($foreign.Count -gt 0) {
                $status = 'WARN'
                $problems += "PC memakai server DNS di luar daftar kantor ($($foreign -join ', ')); login domain, shared folder, dan printer bisa bermasalah."
                $advices  += 'Hubungi IT untuk mengembalikan setting DNS. Jangan mengubah DNS sendiri.'
            }
        }
        else {
            $data.DNSKantor = '(belum diisi di config.json)'
        }

        $summary = 'Terhubung lewat {0}, IP {1} ({2}), gateway {3}, DNS {4}.' -f `
            $main.Koneksi, ($main.IPv4 -join ', '), $(if ($main.DHCP) { 'otomatis/DHCP' } else { 'statis' }),
            ($main.Gateway -join ', '), $(if ($main.DNS.Count) { $main.DNS -join ', ' } else { '-' })

        if ($status -eq 'OK') {
            return New-CheckResult -Status OK -Message $summary -Data $data
        }
        New-CheckResult -Status $status `
            -Message ("{0} {1}" -f $summary, ($problems -join ' ')) `
            -Advice (($advices | Select-Object -Unique) -join ' ') `
            -Data $data
    }
}
