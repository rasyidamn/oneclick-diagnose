# Perbaikan: restart PC dengan jeda 60 detik. Tidak perlu admin.
@{
    Id            = 'RestartPC'
    Name          = 'Restart PC'
    Description   = 'PC akan restart dalam 60 detik. SIMPAN SEMUA PEKERJAAN ANDA DULU. Untuk membatalkan, buka Command Prompt lalu ketik: shutdown /a'
    RequiresAdmin = $false
    TimeoutSec    = 30
    Script        = {
        param($Config)
        shutdown.exe /r /t 60 /c "Restart dari ITDiag. Simpan pekerjaan Anda. (Batalkan: shutdown /a)" 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) { return New-FixResult -Success $true -Message 'PC akan restart dalam 60 detik. Simpan pekerjaan Anda sekarang.' }
        New-FixResult -Success $false -Message "Restart tidak dapat dijadwalkan (kode $LASTEXITCODE). Restart manual lewat Start > Power > Restart."
    }
}
