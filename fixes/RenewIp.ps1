# Perbaikan: minta alamat IP baru dari DHCP. Aman; tidak perlu admin.
@{
    Id            = 'RenewIp'
    Name          = 'Minta alamat IP baru'
    Description   = 'Meminta alamat IP baru dari jaringan (DHCP). Koneksi jaringan bisa terputus beberapa detik.'
    RequiresAdmin = $false
    TimeoutSec    = 90
    Script        = {
        param($Config)
        $out = ipconfig.exe /renew 2>&1 | Out-String
        Start-Sleep -Seconds 2
        $ips = @(Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True' |
            Where-Object { $_.DefaultIPGateway } |
            ForEach-Object { Select-DiagIPv4 $_.IPAddress } | Where-Object { $_ -notlike '169.254.*' })
        if ($ips.Count -gt 0) {
            return New-FixResult -Success $true -Message ("PC mendapat alamat IP: {0}." -f ($ips -join ', '))
        }
        New-FixResult -Success $false -Message 'PC masih belum mendapat alamat IP yang benar. Periksa kabel/Wi-Fi atau hubungi IT.' -Data @{ Output = $out.Trim() }
    }
}
