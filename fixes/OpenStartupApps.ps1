# Perbaikan: buka halaman aplikasi startup di Settings. Tidak perlu admin; tidak mengubah apa pun sendiri.
@{
    Id            = 'OpenStartupApps'
    Name          = 'Atur aplikasi startup'
    Description   = 'Membuka Settings > Apps > Startup. Di sana Anda bisa mematikan aplikasi yang tidak perlu ikut berjalan saat PC menyala. ITDiag tidak mematikan apa pun sendiri.'
    RequiresAdmin = $false
    TimeoutSec    = 15
    Script        = {
        param($Config)
        Start-Process -FilePath 'ms-settings:startupapps' -ErrorAction Stop
        New-FixResult -Success $true -Message 'Halaman aplikasi startup dibuka. Matikan aplikasi yang tidak Anda perlukan saat PC menyala.'
    }
}
