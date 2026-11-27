# Perbaikan: batalkan dokumen di antrian printer. Tidak perlu admin (hanya dokumen milik user sendiri).
@{
    Id            = 'ClearPrintQueue'
    Name          = 'Batalkan antrian printer'
    Description   = 'Membatalkan SEMUA dokumen Anda yang sedang menunggu di antrian printer. Dokumen yang dibatalkan perlu dicetak ulang. Dokumen milik orang lain tidak tersentuh.'
    RequiresAdmin = $false
    TimeoutSec    = 60
    Script        = {
        param($Config)
        $removed = 0; $failed = 0
        foreach ($p in @(Get-Printer -ErrorAction Stop)) {
            foreach ($job in @(Get-PrintJob -PrinterObject $p -ErrorAction SilentlyContinue)) {
                try { Remove-PrintJob -InputObject $job -ErrorAction Stop; $removed++ } catch { $failed++ }
            }
        }
        if ($removed -eq 0 -and $failed -eq 0) { return New-FixResult -Success $true -Message 'Antrian printer sudah kosong.' }
        if ($failed -eq 0) { return New-FixResult -Success $true -Message "$removed dokumen dibatalkan. Silakan cetak ulang dokumen Anda." }
        New-FixResult -Success $false -Message "$removed dokumen dibatalkan, $failed gagal (kemungkinan milik user lain). Hubungi IT jika masih macet."
    }
}
