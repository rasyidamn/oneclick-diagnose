# =============================================================================
# Pengecekan #9 - Antivirus
# Membaca Windows Security Center (root\SecurityCenter2): antivirus apa yang
# terpasang, aktif atau tidak, dan apakah definisinya up to date.
#
# Kenapa bukan Get-MpComputerStatus? Itu hanya untuk Microsoft Defender. Di PC
# kantor yang memakai antivirus lain (mis. Kaspersky), Defender sengaja pasif
# sehingga hasilnya akan terlihat "mati" padahal PC terlindungi.
# =============================================================================
@{
    Id            = 'Antivirus'
    Name          = 'Antivirus'
    TimeoutSec    = 20
    RequiresAdmin = $false

    Script = {
        param($Config)

        try {
            $products = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop)
        }
        catch {
            # SecurityCenter2 tidak ada di Windows Server.
            return New-CheckResult -Status SKIP -Message 'Dilewati: Windows Security Center tidak tersedia di PC ini.'
        }

        if ($products.Count -eq 0) {
            return New-CheckResult -Status FAIL `
                -Message 'Tidak ada antivirus yang terdeteksi di PC ini.' `
                -Advice 'Segera hubungi IT.'
        }

        # productState = 3 byte, ditulis heksa 6 digit "AABBCC":
        #   BB: 10/11 = aktif, 00/01 = nonaktif/pasif
        #   CC: 00 = definisi up to date, 10 = kedaluwarsa
        $list = foreach ($p in $products) {
            $hex = '{0:X6}' -f [int]$p.productState
            [pscustomobject]@{
                Name     = [string]$p.displayName
                Enabled  = $hex.Substring(2, 2) -in @('10', '11')
                UpToDate = $hex.Substring(4, 2) -eq '00'
                State    = "0x$hex"
            }
        }
        $data = [ordered]@{
            Antivirus = @($list | ForEach-Object {
                '{0}: {1}, {2} ({3})' -f $_.Name, $(if ($_.Enabled) { 'aktif' } else { 'nonaktif/pasif' }),
                    $(if ($_.UpToDate) { 'up to date' } else { 'definisi kedaluwarsa' }), $_.State
            })
        }

        $active = @($list | Where-Object Enabled)
        if ($active.Count -eq 0) {
            return New-CheckResult -Status FAIL `
                -Message ('Antivirus terpasang tetapi TIDAK aktif: {0}.' -f (($list | ForEach-Object Name) -join ', ')) `
                -Advice 'Jangan membuka file atau flashdisk yang mencurigakan, dan segera hubungi IT.' `
                -Data $data
        }

        $outdated = @($active | Where-Object { -not $_.UpToDate })
        if ($outdated.Count -eq $active.Count) {
            return New-CheckResult -Status WARN `
                -Message ('Antivirus aktif ({0}) tetapi definisi virusnya kedaluwarsa.' -f (($active | ForEach-Object Name) -join ', ')) `
                -Advice 'Pastikan PC tersambung ke jaringan/internet agar antivirus bisa memperbarui diri. Jika tetap kedaluwarsa, hubungi IT.' `
                -Data $data
        }

        New-CheckResult -Status OK `
            -Message ('Antivirus aktif dan up to date: {0}.' -f (($active | Where-Object UpToDate | ForEach-Object Name) -join ', ')) `
            -Data $data
    }
}
