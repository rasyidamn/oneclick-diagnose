# ITDiag — Diagnosa PC Sekali Klik

Alat diagnosa lokal untuk PC Windows 10/11 kantor. User cukup double-click, tekan
**Mulai Diagnosa**, lalu alat ini memeriksa kondisi PC, menjelaskan masalahnya dalam bahasa
awam, menawarkan perbaikan yang aman, dan membuat laporan HTML + JSON.
Laporan **hanya disimpan di PC user**, tidak dikirim ke share/server mana pun.

- PowerShell 5.1 bawaan Windows, **tanpa instal apa pun** dan tanpa modul tambahan
- **Bisa dijalankan user biasa.** Hak admin bersifat opsional:
  - pengecekan khusus admin otomatis `SKIP` jika dijalankan user biasa,
  - perbaikan khusus admin memunculkan dialog UAC (IT bisa memasukkan password admin di PC user).
- Tidak mengunduh atau menjalankan apa pun dari internet
- Semua nilai khusus kantor ada di `config.json`

> Versi 0.3.0: 12 pengecekan + 11 perbaikan aman + GUI (tajam di layar 125%/150%) + installer aman.
> Drive mapping menyusul
> (menunggu keputusan format daftar mapping per user).

---

## 1. Cara menjalankan

### Untuk user: GUI (paling mudah)
Double-click shortcut **Diagnosa PC** di desktop (dibuat installer, lihat bagian 1a), atau
**`Jalankan-Diagnosa.cmd`**, lalu tekan **Mulai Diagnosa**.

- Tabel menampilkan hasil tiap pengecekan dengan warna (hijau/kuning/merah/abu-abu).
- Klik satu baris untuk melihat penjelasan, saran, dan tombol **Perbaiki: ...** jika ada.
- **Buka Laporan** membuka laporan HTML; **Buka Folder Laporan** membuka foldernya.
- **Perbaikan Lain...** berisi semua perbaikan (berguna untuk IT).

### 1a. Pemasangan aman (WAJIB sebelum memakai fitur admin)

**Kenapa?** Perbaikan admin (UAC) dan "Run as administrator" menjalankan script ITDiag dengan
hak admin. Jika script itu ada di folder yang bisa diubah user biasa (mis. drive `E:\`, Desktop,
flashdisk), user atau virus bisa menyisipkan kode ke script tersebut. Kode itu ikut berjalan
sebagai admin begitu IT mengetik password di dialog UAC. Folder `C:\Program Files` hanya bisa
diubah admin, jadi aman.

**Cara memasang** (PowerShell "Run as administrator", di folder proyek):
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\Install-ITDiag.ps1
```
Installer akan:
1. menyalin aplikasi ke `C:\Program Files\ITDiag` (versi lama dihapus dulu);
2. menormalkan izin (pemilik Administrators, mewarisi izin Program Files);
3. memverifikasi bahwa hanya admin/SYSTEM yang bisa mengubah file;
4. membuat shortcut **Diagnosa PC** di desktop semua user.

Opsi lain: `-Uninstall` (hapus), `-NoShortcut`.
Exit code: 0 berhasil, 1 bukan admin, 2 verifikasi gagal, 3 error lain.

**Ke 120 PC lewat GPO** (berjalan sebagai SYSTEM setiap PC menyala):
`Computer Configuration > Policies > Windows Settings > Scripts > Startup`, program `powershell.exe`,
parameter `-NoProfile -ExecutionPolicy Bypass -File "\\server\share\ITDiag\tools\Install-ITDiag.ps1"`.
Folder di share **harus read-only** untuk user biasa, karena sumber yang bisa diubah user
menimbulkan celah yang sama.

**Akibat yang perlu diketahui:**
- Mengubah `config.json` di PC sekarang perlu admin. Ini bagus, karena user tidak bisa
  mengubahnya. Ubah di folder sumber, lalu pasang ulang.
- ITDiag memeriksa sendiri lokasinya (`Test-DiagInstallSecure`) dan menolak fitur admin jika
  lokasinya tidak aman. Pemeriksaan ini hanya **jaring pengaman** agar IT tidak tidak sengaja
  memakai fitur admin dari folder yang salah. Ia tidak bisa melindungi dari script yang sudah
  diubah, karena penyerang juga bisa menghapus pemeriksaannya. Perlindungan yang sebenarnya
  adalah lokasi Program Files.

**Kebiasaan aman saat mengetik password admin di PC user:**
- Di dialog UAC, klik **Show more details**. Path script harus diawali
  `C:\Program Files\ITDiag\`. Jika tidak, batalkan.
- Pakai akun **admin lokal** (idealnya LAPS, berbeda di tiap PC), **bukan Domain Admin**.
  Jika PC user ternyata terinfeksi, yang bocor hanya akun admin PC itu, bukan seluruh domain.

### Untuk IT: mode admin
Klik kanan `Jalankan-Diagnosa.cmd` **di `C:\Program Files\ITDiag`** lalu pilih **Run as administrator**.
Pengecekan khusus admin (File Sistem Windows, suhu/keausan SSD) ikut dijalankan.
Dari lokasi lain (mis. flashdisk, Desktop, share yang bisa ditulis user) ITDiag **menolak** berjalan
sebagai admin. Alasannya ada di bagian 1a.

### Untuk IT: versi konsol
```powershell
Jalankan-Diagnosa-Konsol.cmd                         # diagnosa di jendela teks
Jalankan-Diagnosa-Konsol.cmd -Only Network,Connectivity
Jalankan-Diagnosa-Konsol.cmd -ListFixes              # daftar perbaikan
Jalankan-Diagnosa-Konsol.cmd -Fix FlushDns           # jalankan satu perbaikan (dengan konfirmasi)
```
Atau langsung: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\ITDiag.ps1 ...`

| Parameter (ITDiag.ps1) | Fungsi |
|---|---|
| `-Only A,B` | Jalankan pengecekan tertentu saja (lihat `Id` di tabel bagian 4) |
| `-NoOpen` | Jangan buka laporan HTML di browser |
| `-NoPause` | Jangan menunggu Enter di akhir (untuk otomatisasi) |
| `-ListFixes` | Tampilkan daftar perbaikan |
| `-Fix <Id>` | Jalankan satu perbaikan; selalu minta konfirmasi kecuali `-Yes` |
| `-ConfigPath <file>` / `-ChecksPath <folder>` | Pakai config/folder pengecekan lain (untuk tes) |

Exit code diagnosa: `0` = OK, `1` = ada WARN, `2` = ada FAIL, `99` = script error.
Exit code perbaikan: `0` = berhasil, `3` = gagal/dibatalkan.

Parameter GUI (`ITDiag-GUI.ps1`): `-AutoRun` (langsung mulai), `-ScreenshotPath <png>`
(khusus pengujian: simpan gambar jendela lalu tutup).

### Soal ExecutionPolicy (penting)
Secara default Windows melarang menjalankan file `.ps1` (policy `Restricted`).
Ada tiga cara menghadapinya, dari yang paling disarankan:

1. **Pakai launcher `.cmd`** (sudah disiapkan). Launcher ini menjalankan
   `powershell.exe -ExecutionPolicy Bypass`. `Bypass` **hanya berlaku untuk proses
   itu saja**: tidak mengubah setting PC dan tidak perlu admin.
2. Jalankan perintah manual dengan `-ExecutionPolicy Bypass`.
3. (Tidak disarankan untuk semua PC) `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`,
   karena ini mengubah setting user secara permanen.

**Pengecualian:** jika GPO kantor mengatur policy di level *MachinePolicy* atau
*UserPolicy*, policy GPO itu menang dan `-ExecutionPolicy Bypass` diabaikan.
Cek dengan `Get-ExecutionPolicy -List`.

**"Mark of the Web":** file yang diunduh dari internet/email, atau disalin dari share
yang dianggap zona Internet, diberi tanda oleh Windows. Jika muncul peringatan
keamanan, buka blokirnya sekali:
```powershell
Get-ChildItem -Path .\ -Recurse | Unblock-File
```

---

## 2. Mengisi config.json

`config.json` **tidak disimpan di Git** (ada di `.gitignore`) karena berisi data jaringan kantor.
Setelah clone/download, salin template-nya dulu:
```powershell
Copy-Item config.example.json config.json
```
lalu isi nilainya. Tanpa `config.json`, ITDiag dan installer menampilkan pesan untuk melakukan langkah ini.

Semua nilai yang diawali `ISI_` **belum diisi**. Pengecekan yang membutuhkannya akan
berstatus `SKIP`.

| Key | Isi | Contoh |
|---|---|---|
| `Domain` | Nama domain AD | `kantor.local` |
| `Gateway` | IP gateway kantor (boleh daftar jika ada beberapa VLAN) | `"10.0.1.1"` atau `["10.0.1.1", "10.0.2.1"]` |
| `DnsServers` | Daftar IP DNS internal/DC | `["10.0.0.10"]` |
| `FileServer` | IP/nama file server | `10.0.0.20` |
| `DriveMappings` | (belum dipakai) drive yang seharusnya ada | `{ "Letter": "S:", "Path": "\\\\10.0.0.20\\Shared" }` |
| `InternetHosts` | Host untuk tes internet | `Ping: ["8.8.8.8"], Resolve: ["google.com"]` |
| `TimeoutSec.Default` | Timeout default per pengecekan (detik) | `20` |

`Thresholds` (ambang batas):

| Key | Arti | Default |
|---|---|---|
| `DiskWarnPct` / `DiskFailPct` | Sisa disk C: (%) untuk WARN / FAIL | 15 / 5 |
| `UptimeWarnDays` | PC tidak di-restart lebih dari N hari → WARN | 14 |
| `PasswordWarnDays` | Password kedaluwarsa dalam ≤ N hari → WARN | 7 |
| `PingTimeoutMs` / `PingCount` | Timeout per ping & jumlah percobaan | 1000 / 2 |
| `UpdateWarnDays` / `UpdateFailDays` | Umur patch Windows terakhir (hari) | 45 / 90 |
| `EventLookbackDays` | Rentang Event Log yang diperiksa (hari) | 7 |
| `CrashWarnCount` / `CrashFailCount` | Jumlah mati mendadak dalam rentang di atas | 1 / 3 |
| `RamWarnPct` | Pemakaian RAM (%) → WARN | 90 |
| `CpuWarnPct` | Rata-rata CPU 3 detik (%) → WARN | 85 |
| `DiskBusyWarnPct` | Kesibukan disk (%) → WARN | 90 |
| `StartupWarnCount` | Jumlah aplikasi startup aktif → WARN | 15 |
| `AppCrashWarnCount` | Crash satu aplikasi dalam `EventLookbackDays` → WARN | 3 |

**Perhatian, backslash di JSON harus ditulis ganda.** `\\server\share` ditulis
`"\\\\server\\share"`. Jika config rusak, ITDiag menampilkan pesan yang jelas
dan tidak crash.

---

## 3. Lokasi laporan & log

| Apa | Lokasi |
|---|---|
| Laporan | `%LOCALAPPDATA%\ITDiag\reports\ITDiag_<HOSTNAME>_<yyyyMMdd-HHmmss>.html` / `.json` |
| Log (satu file per hari) | `%LOCALAPPDATA%\ITDiag\logs\ITDiag_<yyyyMMdd>.log` |

Laporan **tidak** disalin ke share mana pun. Jika IT membutuhkan laporannya, minta user
mengirim file `.html` tersebut (mis. lewat email/chat internal), atau buka langsung di PC user.
Catatan: perbaikan yang dijalankan lewat UAC dengan akun admin lain menulis log-nya di
profil akun admin tersebut.

---

## 4. Daftar pengecekan & perbaikan

| Id | Pengecekan | Admin? | Perbaikan yang ditawarkan |
|---|---|---|---|
| `SystemInfo` | Hostname, user, versi Windows, uptime | – | RestartPC |
| `Network` | Adapter, IP, APIPA 169.254.x.x, gateway, DNS | – | RenewIp |
| `Connectivity` | Ping gateway & file server, resolve domain, internet | – | FlushDns |
| `ADAccount` | DC terjangkau, akun terkunci/nonaktif, password (kedaluwarsa) | – | ChangePassword |
| `DiskSpace` | Sisa ruang disk C: | – | CleanTemp |
| `Printer` | Print Spooler, status printer, ping printer, antrian macet, printer default | – | RestartSpooler (admin), ClearPrintQueue |
| `WindowsUpdate` | Umur patch Windows terakhir, menunggu restart | – | OpenWindowsUpdate, RestartPC |
| `Antivirus` | Antivirus aktif & up to date (Windows Security Center) | – | – |
| `DiskHealth` | Status SMART, error disk di Event Log; suhu/keausan SSD jika admin | sebagian | – |
| `Stability` | Mati mendadak / blue screen, pemakaian RAM | – | RestartPC |
| `SystemFiles` | Integritas file sistem (DISM CheckHealth) | **ya** | RunSfc (admin) |
| `Performance` | CPU & proses terberat, kesibukan disk, jumlah aplikasi startup, aplikasi yang sering crash | – | OpenStartupApps, RestartPC |

Perbaikan tambahan di menu **Perbaikan Lain...**: `GpUpdate` (perbarui Group Policy user).

Prinsip perbaikan "aman":
- **Tidak pernah dijalankan otomatis.** Selalu lewat tombol + dialog konfirmasi yang
  menjelaskan efek sampingnya.
- Tidak menghapus data user (CleanTemp hanya menghapus folder TEMP yang berumur > 2 hari;
  dokumen, Downloads, dan Recycle Bin tidak disentuh).
- Tidak mengubah setting keamanan (mis. RestartSpooler tidak menyalakan Spooler yang sengaja
  di-*Disable*) dan tidak mengunduh apa pun.

---

## 5. Struktur proyek

```
Jalankan-Diagnosa.cmd         Launcher GUI (untuk user)
Jalankan-Diagnosa-Konsol.cmd  Launcher konsol (untuk IT)
ITDiag-GUI.ps1                GUI WinForms
ITDiag.ps1                    Versi konsol + mode -Fix / -ListFixes (juga dipakai proses UAC)
config.example.json           Template config (di Git); salin menjadi config.json
config.json                   Semua nilai khusus kantor (TIDAK di Git, lihat .gitignore)
lib/Core.ps1                  Helper untuk pengecekan & perbaikan (New-CheckResult, New-FixResult,
                              Invoke-DiagPing, ...) -> dimuat ke runspace setiap pengecekan
lib/Engine.ps1                Config, log, timeout (runspace), penemuan & eksekusi pengecekan/perbaikan
lib/Report.ps1                Laporan HTML/JSON (lokal)
checks/NN-Nama.ps1            Satu file = satu pengecekan (otomatis ditemukan, urut nama)
fixes/Nama.ps1                Satu file = satu perbaikan aman
tools/Install-ITDiag.ps1      Installer ke C:\Program Files\ITDiag + shortcut (jalankan sebagai admin)
```

Status hasil:

| Status | Arti |
|---|---|
| `OK` | Baik |
| `WARN` | Perlu diperhatikan |
| `FAIL` | Bermasalah |
| `SKIP` | Dilewati (perlu admin / config belum diisi) dan tidak memengaruhi status keseluruhan |

Status keseluruhan = status terburuk dari semua pengecekan.

---

## 6. Cara menambah pengecekan baru

1. Buat file baru di `checks\`, misalnya `checks\14-Contoh.ps1`.
   Awalan angka menentukan urutan tampil.
2. Isi file dengan **satu hashtable** seperti template berikut:

```powershell
@{
    Id            = 'Contoh'            # unik, tanpa spasi (dipakai di -Only dan JSON)
    Name          = 'Contoh Pengecekan' # judul yang dilihat user
    TimeoutSec    = 15                  # opsional; default dari config TimeoutSec.Default
    RequiresAdmin = $false              # $true = otomatis SKIP jika bukan admin

    Script = {
        param($Config)                  # isi config.json

        # 1) Cek config yang dibutuhkan
        if (-not (Test-ConfigValue $Config.FileServer)) {
            return New-CheckResult -Status SKIP -Message 'Dilewati: FileServer belum diisi di config.json.'
        }

        # 2) Ambil data (pakai -ErrorAction Stop agar error tertangkap engine)
        $nilai = 42

        # 3) Nilai & kembalikan SATU hasil (opsional: -FixId untuk menawarkan tombol perbaikan)
        if ($nilai -gt 40) {
            return New-CheckResult -Status WARN `
                -Message 'Pesan singkat yang dipahami user awam.' `
                -Advice  'Saran tindakan untuk user.' `
                -Data    ([ordered]@{ Nilai = $nilai }) `
                -FixId   'FlushDns'
        }
        New-CheckResult -Status OK -Message 'Semua baik.' -Data ([ordered]@{ Nilai = $nilai })
    }
}
```

3. Tes hanya pengecekan itu:
   ```powershell
   .\ITDiag.ps1 -Only Contoh -NoOpen -NoPause
   ```

Aturan penting di dalam `Script`:
- Scriptblock berjalan di **runspace terpisah**. Ia hanya bisa memakai `$Config` dan
  fungsi dari `lib\Core.ps1`, bukan variabel/fungsi dari `ITDiag.ps1`.
- Jangan pakai `Write-Host` atau `Read-Host`. Kembalikan hasil lewat `New-CheckResult`.
- Pakai `[ordered]@{}` untuk `Data` agar urutan tampil di laporan rapi.
- Error yang tidak tertangkap dan timeout **tidak** menghentikan pengecekan lain.
  Hasilnya otomatis `FAIL` dan detail teknisnya masuk log.
- Simpan file sebagai **UTF-8 with BOM**. Tanpa BOM, PS 5.1 membaca file sebagai ANSI
  sehingga huruf non-ASCII bisa rusak.

## 7. Cara menambah perbaikan baru

Buat `fixes\NamaPerbaikan.ps1` (format lengkap ada di `fixes\README.md`):

```powershell
@{
    Id            = 'NamaPerbaikan'
    Name          = 'Teks tombol'
    Description   = 'Apa yang dilakukan dan efek sampingnya (ditampilkan di konfirmasi).'
    RequiresAdmin = $false
    TimeoutSec    = 60
    Script        = { param($Config); New-FixResult -Success $true -Message 'Hasil untuk user.' }
}
```
Lalu rujuk dari pengecekan dengan `New-CheckResult ... -FixId 'NamaPerbaikan'`.
Tes: `.\ITDiag.ps1 -Fix NamaPerbaikan`.

---

## 8. Troubleshooting

| Gejala | Penyebab / solusi |
|---|---|
| GUI tidak muncul sama sekali | Jalankan `Jalankan-Diagnosa-Konsol.cmd` untuk melihat pesan error; cek log |
| "running scripts is disabled" | Jalankan lewat launcher `.cmd`; cek `Get-ExecutionPolicy -List` (GPO?) |
| "config.json tidak valid" | Biasanya koma hilang/lebih atau backslash tidak ganda |
| Pengecekan `SKIP` "config belum diisi" | Isi nilai `ISI_...` di config.json |
| `SKIP` "perlu hak admin" | Normal untuk user biasa; IT bisa menjalankan dengan Run as administrator |
| Perbaikan admin "Dibatalkan: izin admin tidak diberikan" | Dialog UAC ditolak/ditutup |
| Perbaikan admin "Demi keamanan... hanya bisa dijalankan jika ITDiag dipasang..." | ITDiag dijalankan dari folder yang bisa diubah user biasa. Pasang dengan `tools\Install-ITDiag.ps1` (bagian 1a). Detail folder/izin yang bermasalah ada di log |
| Run as administrator langsung ditolak (konsol exit code 4) | Sama: jalankan dari `C:\Program Files\ITDiag` |
| Installer "VERIFIKASI GAGAL" | Ada izin tambahan di Program Files (jarang). Lihat daftar yang ditampilkan, perbaiki ACL-nya |
| Pengecekan Performa WARN karena crash aplikasi Windows (mis. `clipesu.exe`) | Komponen Windows yang crash biasanya membaik setelah Windows Update/restart; laporkan jika berulang |
| Ingin tahu detail error | Buka file log di `%LOCALAPPDATA%\ITDiag\logs` |
