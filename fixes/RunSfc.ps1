# Perbaikan: jalankan System File Checker. PERLU ADMIN. Lama (10-30 menit).
@{
    Id            = 'RunSfc'
    Name          = 'Perbaiki file sistem (SFC)'
    Description   = 'Menjalankan "sfc /scannow" di jendela terpisah untuk memeriksa dan memperbaiki file sistem Windows. Memakan 10-30 menit; PC tetap bisa dipakai. Memerlukan hak admin.'
    RequiresAdmin = $true
    TimeoutSec    = 30
    Script        = {
        param($Config)
        # Dijalankan di jendela cmd tersendiri (/k = jendela tetap terbuka agar hasilnya bisa dibaca).
        Start-Process -FilePath 'cmd.exe' -ArgumentList '/k', 'title ITDiag - SFC && sfc /scannow' -ErrorAction Stop
        New-FixResult -Success $true -Message 'SFC berjalan di jendela terpisah. Tunggu sampai 100% lalu baca hasilnya, kemudian restart PC.'
    }
}
