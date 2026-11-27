# Perbaikan: bersihkan cache DNS. Aman; tidak perlu admin.
@{
    Id            = 'FlushDns'
    Name          = 'Bersihkan cache DNS'
    Description   = 'Menghapus catatan alamat server yang tersimpan sementara di PC ini, supaya PC menanyakan ulang ke server DNS kantor. Tidak menghapus data apa pun.'
    RequiresAdmin = $false
    TimeoutSec    = 30
    Script        = {
        param($Config)
        $out = ipconfig.exe /flushdns 2>&1 | Out-String
        if ($LASTEXITCODE -eq 0) { return New-FixResult -Success $true -Message 'Cache DNS berhasil dibersihkan. Coba lagi aplikasi yang tadi bermasalah.' }
        New-FixResult -Success $false -Message 'Gagal membersihkan cache DNS.' -Data @{ Output = $out.Trim() }
    }
}
