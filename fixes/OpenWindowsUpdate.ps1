# Perbaikan: buka halaman Windows Update di Settings. Tidak perlu admin; tidak memasang apa pun sendiri.
@{
    Id            = 'OpenWindowsUpdate'
    Name          = 'Buka Windows Update'
    Description   = 'Membuka halaman Settings > Windows Update. ITDiag tidak memasang update sendiri; Anda yang menekan tombol di halaman tersebut.'
    RequiresAdmin = $false
    TimeoutSec    = 15
    Script        = {
        param($Config)
        Start-Process -FilePath 'ms-settings:windowsupdate' -ErrorAction Stop
        New-FixResult -Success $true -Message 'Halaman Windows Update dibuka. Tekan "Check for updates" atau pasang update yang tersedia.'
    }
}
