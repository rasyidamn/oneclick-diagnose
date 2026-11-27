# =============================================================================
# Pengecekan #12 - Integritas file sistem Windows  [PERLU ADMIN]
# Memakai DISM "CheckHealth" (Repair-WindowsImage -CheckHealth): cepat (detik),
# hanya MEMBACA penanda kerusakan yang sudah tercatat, tidak memperbaiki apa pun
# dan tidak mengunduh apa pun.
#
# Kenapa bukan sfc /scannow? Itu memakan 10-30 menit dan langsung memperbaiki,
# jadi tidak cocok untuk diagnosa sekali klik. sfc disediakan sebagai tombol
# perbaikan (fixes\RunSfc.ps1).
# =============================================================================
@{
    Id            = 'SystemFiles'
    Name          = 'File Sistem Windows'
    TimeoutSec    = 120
    RequiresAdmin = $true      # tanpa admin -> otomatis SKIP "perlu admin"

    Script = {
        param($Config)

        $r = Repair-WindowsImage -Online -CheckHealth -ErrorAction Stop
        $state = [string]$r.ImageHealthState
        $data = [ordered]@{ ImageHealthState = $state }

        switch ($state) {
            'Healthy' {
                New-CheckResult -Status OK -Message 'File sistem Windows tidak tercatat rusak.' -Data $data
            }
            'Repairable' {
                New-CheckResult -Status WARN `
                    -Message 'Windows mencatat ada file sistem yang rusak, tetapi masih bisa diperbaiki.' `
                    -Advice 'IT dapat menjalankan perbaikan file sistem (SFC). Prosesnya 10-30 menit.' `
                    -Data $data -FixId 'RunSfc'
            }
            default {
                New-CheckResult -Status FAIL `
                    -Message "File sistem Windows rusak dan tidak dapat diperbaiki otomatis (status: $state)." `
                    -Advice 'Backup data penting dan hubungi IT; kemungkinan Windows perlu diperbaiki/instal ulang.' `
                    -Data $data
            }
        }
    }
}
