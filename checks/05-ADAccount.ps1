# =============================================================================
# Pengecekan #5 - Akun domain (Active Directory)
# Apakah server domain (DC) bisa dihubungi, dan status akun user yang login:
# terkunci, password kedaluwarsa, atau akan kedaluwarsa dalam N hari.
#
# Memakai ADSI (System.DirectoryServices, bawaan .NET), BUKAN modul
# ActiveDirectory (tidak terpasang di PC user) dan BUKAN "net user /domain"
# (teks output-nya mengikuti bahasa Windows, mudah rusak saat di-parsing).
# Semua atribut yang dibaca boleh dibaca oleh user biasa untuk akunnya sendiri.
# =============================================================================
@{
    Id            = 'ADAccount'
    Name          = 'Akun Domain (Password & Server Domain)'
    TimeoutSec    = 30
    RequiresAdmin = $false

    Script = {
        param($Config)

        $warnDays = Get-ConfigNumber $Config.Thresholds.PasswordWarnDays 7
        $idCulture = [System.Globalization.CultureInfo]::GetCultureInfo('id-ID')

        # Bit penting di userAccountControl / msDS-User-Account-Control-Computed
        $UF_ACCOUNTDISABLE       = 0x2
        $UF_LOCKOUT              = 0x10
        $UF_DONT_EXPIRE_PASSWD   = 0x10000
        $UF_PASSWORD_EXPIRED     = 0x800000

        $account = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        $sam     = $env:USERNAME

        # Akun lokal: "domain"-nya sama dengan nama komputer.
        if ($env:USERDOMAIN -eq $env:COMPUTERNAME) {
            return New-CheckResult -Status SKIP `
                -Message "Dilewati: Anda login dengan akun lokal PC ($account), bukan akun domain." `
                -Data ([ordered]@{ Akun = $account })
        }

        $domain = if (Test-ConfigValue $Config.Domain) { [string]$Config.Domain } elseif ($env:USERDNSDOMAIN) { $env:USERDNSDOMAIN } else { $null }
        if (-not $domain) {
            return New-CheckResult -Status SKIP -Message 'Dilewati: nama domain belum diisi di config.json.'
        }

        $data = [ordered]@{
            Akun          = $account
            Domain        = $domain
            ServerLogon   = ($env:LOGONSERVER -replace '^\\\\', '')
        }

        # --- 1. Hubungi DC lewat RootDSE -------------------------------------
        # PENTING: PowerShell menampilkan atribut LDAP sebagai properti objek
        # DirectoryEntry, sehingga properti .NET aslinya harus lewat .psbase.
        try {
            $rootDse = New-Object System.DirectoryServices.DirectoryEntry("LDAP://$domain/RootDSE")
            $rootDse.psbase.RefreshCache()        # di sinilah koneksi benar-benar dibuat
            $dcName = [string]$rootDse.psbase.Properties['dnsHostName'].Value
            $baseDn = [string]$rootDse.psbase.Properties['defaultNamingContext'].Value
            if (-not $baseDn) { throw 'Jawaban RootDSE kosong.' }
            $data.ServerDomain = $dcName
        }
        catch {
            $data.Error = $_.Exception.Message.Trim()
            return New-CheckResult -Status WARN `
                -Message 'Tidak dapat menghubungi server domain, sehingga status akun dan password tidak bisa diperiksa.' `
                -Advice 'Jika Anda di kantor, pastikan tersambung ke jaringan kantor lalu jalankan ulang; jika tetap gagal, hubungi IT. Jika Anda di luar kantor, ini normal.' `
                -Data $data
        }

        # --- 2. Cari akun user ------------------------------------------------
        # Escape karakter khusus filter LDAP ( \ * ( ) ) agar filter tidak rusak.
        $samEsc = $sam -replace '\\', '\5c' -replace '\*', '\2a' -replace '\(', '\28' -replace '\)', '\29'
        $searcher = New-Object System.DirectoryServices.DirectorySearcher
        $searcher.SearchRoot    = New-Object System.DirectoryServices.DirectoryEntry("LDAP://$dcName/$baseDn")
        $searcher.Filter        = "(&(objectCategory=person)(objectClass=user)(sAMAccountName=$samEsc))"
        $searcher.ClientTimeout = [TimeSpan]::FromSeconds(10)
        foreach ($p in @('distinguishedName', 'displayName', 'userAccountControl', 'pwdLastSet')) {
            [void]$searcher.PropertiesToLoad.Add($p)
        }
        $user = $searcher.FindOne()
        if (-not $user) {
            return New-CheckResult -Status FAIL `
                -Message "Akun $account tidak ditemukan di domain." `
                -Advice 'Hubungi IT.' `
                -Data $data
        }

        function Get-Prop($result, [string]$name) {
            $key = $name.ToLower()
            if ($result.Properties.Contains($key) -and $result.Properties[$key].Count -gt 0) { return $result.Properties[$key][0] }
            return $null
        }

        $dn  = [string](Get-Prop $user 'distinguishedName')
        $uac = [int](Get-Prop $user 'userAccountControl')
        $pwdLastSet = [int64](Get-Prop $user 'pwdLastSet')
        $data.Nama = [string](Get-Prop $user 'displayName')

        # --- 3. Atribut "constructed" (dihitung DC) hanya keluar lewat base search
        $base = New-Object System.DirectoryServices.DirectorySearcher
        $base.SearchRoot    = New-Object System.DirectoryServices.DirectoryEntry("LDAP://$dcName/" + ($dn -replace '/', '\/'))
        $base.SearchScope   = [System.DirectoryServices.SearchScope]::Base
        $base.Filter        = '(objectClass=*)'
        $base.ClientTimeout = [TimeSpan]::FromSeconds(10)
        foreach ($p in @('msDS-UserPasswordExpiryTimeComputed', 'msDS-User-Account-Control-Computed')) {
            [void]$base.PropertiesToLoad.Add($p)
        }
        $computed    = $base.FindOne()
        $uacComputed = [int](Get-Prop $computed 'msDS-User-Account-Control-Computed')
        $expiryRaw   = Get-Prop $computed 'msDS-UserPasswordExpiryTimeComputed'

        if ($pwdLastSet -gt 0) {
            $data.PasswordDiganti = [datetime]::FromFileTime($pwdLastSet).ToString('dd MMMM yyyy HH:mm', $idCulture)
        }

        # --- 4. Penilaian -----------------------------------------------------
        $changeAdvice = 'Tekan Ctrl+Alt+Del lalu pilih "Change a password" (Ubah kata sandi) saat PC tersambung ke jaringan kantor. Jika tidak bisa, hubungi IT.'

        if ($uac -band $UF_ACCOUNTDISABLE) {
            return New-CheckResult -Status FAIL -Message 'Akun domain Anda dinonaktifkan.' -Advice 'Hubungi IT.' -Data $data
        }
        if ($uacComputed -band $UF_LOCKOUT) {
            return New-CheckResult -Status FAIL `
                -Message 'Akun domain Anda sedang TERKUNCI (biasanya karena salah memasukkan password berkali-kali).' `
                -Advice 'Hubungi IT untuk membuka kunci akun. Periksa juga HP/laptop lain yang mungkin masih menyimpan password lama (mis. Wi-Fi kantor atau email).' `
                -Data $data
        }
        if ($pwdLastSet -eq 0) {
            return New-CheckResult -Status FAIL `
                -Message 'Anda diwajibkan mengganti password domain.' `
                -Advice $changeAdvice -Data $data -FixId 'ChangePassword'
        }

        $neverExpires = ($uac -band $UF_DONT_EXPIRE_PASSWD) -or ($null -eq $expiryRaw) -or ([int64]$expiryRaw -eq [int64]::MaxValue) -or ([int64]$expiryRaw -le 0)
        if ($neverExpires -and -not ($uacComputed -band $UF_PASSWORD_EXPIRED)) {
            $data.PasswordBerlakuSampai = 'tidak ada batas'
            return New-CheckResult -Status OK `
                -Message "Akun $account aktif; password tidak memiliki masa berlaku. Server domain: $dcName." `
                -Data $data
        }

        $expiry   = [datetime]::FromFileTime([int64]$expiryRaw)
        $daysLeft = [math]::Floor(($expiry - (Get-Date)).TotalDays)
        $expiryText = $expiry.ToString('dd MMMM yyyy HH:mm', $idCulture)
        $data.PasswordBerlakuSampai = $expiryText
        $data.SisaHari = $daysLeft

        if (($uacComputed -band $UF_PASSWORD_EXPIRED) -or $expiry -le (Get-Date)) {
            return New-CheckResult -Status FAIL `
                -Message "Password domain Anda sudah kedaluwarsa (sejak $expiryText)." `
                -Advice $changeAdvice -Data $data -FixId 'ChangePassword'
        }
        if ($daysLeft -le $warnDays) {
            $when = if ($daysLeft -lt 1) { 'hari ini' } else { "dalam $daysLeft hari" }
            return New-CheckResult -Status WARN `
                -Message "Password domain Anda akan kedaluwarsa $when ($expiryText)." `
                -Advice ('Ganti password sekarang agar tidak terkunci: ' + $changeAdvice) `
                -Data $data -FixId 'ChangePassword'
        }
        New-CheckResult -Status OK `
            -Message "Akun $account aktif; password berlaku sampai $expiryText ($daysLeft hari lagi). Server domain: $dcName." `
            -Data $data
    }
}
