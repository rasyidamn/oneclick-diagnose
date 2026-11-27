# Perbaikan: buka layar Windows Security (seperti Ctrl+Alt+Del) untuk ganti password. Tidak perlu admin.
@{
    Id            = 'ChangePassword'
    Name          = 'Ganti password'
    Description   = 'Membuka layar Windows Security (sama seperti menekan Ctrl+Alt+Del). Pilih "Change a password" / "Ubah kata sandi". PC harus tersambung ke jaringan kantor.'
    RequiresAdmin = $false
    TimeoutSec    = 15
    Script        = {
        param($Config)
        try {
            (New-Object -ComObject Shell.Application).WindowsSecurity()
            New-FixResult -Success $true -Message 'Layar Windows Security dibuka. Pilih "Change a password" lalu ikuti petunjuknya.'
        }
        catch {
            New-FixResult -Success $false -Message 'Layar tidak dapat dibuka otomatis. Tekan Ctrl+Alt+Del di keyboard, lalu pilih "Change a password".'
        }
    }
}
