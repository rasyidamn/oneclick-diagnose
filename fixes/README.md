# fixes/

Satu file = satu perbaikan yang AMAN. Format:

```powershell
@{
    Id            = 'FlushDns'               # dirujuk dari pengecekan lewat New-CheckResult -FixId 'FlushDns'
    Name          = 'Bersihkan cache DNS'    # teks tombol
    Description   = 'Apa yang dilakukan...'  # ditampilkan di dialog konfirmasi
    RequiresAdmin = $false                   # $true = dijalankan lewat UAC (Invoke-DiagFixElevated)
    TimeoutSec    = 30
    Script        = { param($Config) ...; New-FixResult -Success $true -Message '...' }
}
```

Aturan "aman":
- Perbaikan TIDAK PERNAH dijalankan otomatis; selalu lewat tombol + konfirmasi.
- Tidak menghapus data user (dokumen, Downloads, Recycle Bin), tidak mengubah setting keamanan,
  tidak mengunduh apa pun dari internet.
- Deskripsi harus jujur menyebut efek samping (mis. "koneksi terputus beberapa detik").
