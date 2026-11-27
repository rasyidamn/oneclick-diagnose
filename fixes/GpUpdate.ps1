# Perbaikan: perbarui Group Policy user (drive map, printer, setting dari IT). Tidak perlu admin.
@{
    Id            = 'GpUpdate'
    Name          = 'Perbarui setting dari server (Group Policy)'
    Description   = 'Meminta ulang setting dari server domain untuk akun Anda (mis. drive jaringan dan printer yang diatur IT). PC harus tersambung ke jaringan kantor. Bisa memakan waktu hingga 1-2 menit.'
    RequiresAdmin = $false
    TimeoutSec    = 180
    Script        = {
        param($Config)
        # "N" dikirim ke input: jika gpupdate bertanya "logoff sekarang? (Y/N)", jawab tidak (agar tidak menggantung).
        $out = 'N' | gpupdate.exe /target:user /force 2>&1 | Out-String
        if ($LASTEXITCODE -eq 0) { return New-FixResult -Success $true -Message 'Setting dari server berhasil diperbarui. Beberapa perubahan baru berlaku setelah logoff/login ulang.' }
        New-FixResult -Success $false -Message 'Gagal memperbarui setting dari server. Pastikan PC tersambung ke jaringan kantor.' -Data @{ Output = $out.Trim() }
    }
}
