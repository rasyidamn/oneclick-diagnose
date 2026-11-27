# CLAUDE.md — ITDiag (one-click diagnostic)

## Ringkasan proyek
Tools diagnosa lokal sekali-klik untuk ±120 PC Windows 10/11 yang join Active Directory.
Dibuat oleh IT support magang yang **sekaligus belajar**: setiap keputusan teknis perlu
dijelaskan, dalam bahasa Indonesia. Dibangun **bertahap**. Setelah setiap tahap, berhenti
agar user bisa tes di PC kantor.

## Batasan wajib (jangan dilanggar)
- **PowerShell 5.1** bawaan Windows. Tanpa modul eksternal, tanpa instal apa pun.
  Jangan pakai fitur PS 7 (`??`, `?.`, ternary, `-Parallel`, `ConvertFrom-Json -AsHashtable`).
- **Admin OPSIONAL** (keputusan user, menggantikan "harus tanpa admin"): tool tetap harus bisa dijalankan user
  biasa. Check `RequiresAdmin = $true` otomatis `SKIP` "perlu admin" jika bukan admin. Fix `RequiresAdmin = $true`
  dijalankan lewat UAC (`Invoke-DiagFixElevated` -> `ITDiag.ps1 -Fix <Id> -Yes -ResultPath`). JANGAN membuat tool wajib admin.
- **Fitur admin hanya dari lokasi aman** (keputusan user: pasang di `C:\Program Files\ITDiag` via
  `tools/Install-ITDiag.ps1`). `Test-DiagInstallSecure` (Engine.ps1) memeriksa owner + ACE Allow non-InheritOnly
  untuk SID selain Administrators/SYSTEM/TrustedInstaller. Jika tidak aman: `Invoke-DiagFixElevated` menolak TANPA UAC,
  `ITDiag.ps1`/GUI yang sudah admin menolak berjalan (exit 4). Mode user biasa tetap jalan dari mana pun.
  Jangan melemahkan/menghapus guard ini. Proses admin menulis `-ResultPath` dengan `Write-DiagTextFileNew` (CreateNew).
- **Tidak boleh mengunduh/menjalankan apa pun dari internet** (termasuk CDN di HTML).
- **Semua nilai khusus kantor di `config.json`**, tidak di-hardcode. `config.json` ada di `.gitignore` (keputusan user,
  repo GitHub); template `config.example.json` (ISI_...) wajib ikut diperbarui saat menambah key config.
  Jangan menulis IP/domain kantor asli di README/kode. Nilai belum diisi berawalan `ISI_`.
  Cek yang membutuhkannya mengembalikan `SKIP`, bukan FAIL.
- Pesan untuk user: bahasa Indonesia awam + saran tindakan.
- **Laporan hanya disimpan lokal** (`%LOCALAPPDATA%\ITDiag\reports`). Keputusan user: laporan
  TIDAK BOLEH disalin ke share/server. Jangan menambahkan fitur kirim/salin laporan.
- Perbaikan TIDAK PERNAH otomatis: selalu tombol/`-Fix` + konfirmasi. Tidak menghapus data user, tidak mengubah
  setting keamanan, tidak mengunduh (mis. DISM /RestoreHealth sengaja TIDAK dipakai karena mengunduh dari WU).
- Tidak memakai modul ActiveDirectory. Untuk AD pakai **ADSI** (`DirectorySearcher`,
  `msDS-UserPasswordExpiryTimeComputed`), **bukan** parsing `net user /domain`,
  karena output-nya mengikuti bahasa Windows.

## Arsitektur
- `ITDiag-GUI.ps1`: GUI WinForms (launcher utama `Jalankan-Diagnosa.cmd`). Diagnosa & fix berjalan di runspace
  latar belakang; progres via `[hashtable]::Synchronized` + `Queue` yang dibaca `Windows.Forms.Timer`.
  Param uji: `-AutoRun -ScreenshotPath <png>` (lihat Verifikasi).
- `ITDiag.ps1`: versi konsol (`Jalankan-Diagnosa-Konsol.cmd`) + `-ListFixes`, `-Fix <Id>`, `-Yes`, `-ResultPath`.
  Exit code diagnosa 0/1/2/99, fix 0/3/99.
- `lib/Core.ps1`: helper untuk check (`New-CheckResult`, `Test-ConfigValue`, `Get-ConfigNumber`,
  `Test-IsAdmin`, `New-FixResult`, `Invoke-DiagPing`, `Invoke-DiagResolve`, `Select-DiagIPv4`).
  **Dimuat ke dalam runspace setiap check/fix**, jadi harus mandiri
  (tanpa I/O file, tanpa variabel global).
- `lib/Engine.ps1`: `Initialize-DiagEnvironment`, `Write-DiagLog`, `Get-DiagConfig`,
  `Invoke-WithTimeout` (runspace + `WaitOne` + `BeginStop`), `Get-DiagCheck`,
  `Invoke-DiagCheck`, `Invoke-DiagRun` (tampilan lewat callback), `Get-DiagFix`, `Invoke-DiagFix`,
  `Invoke-DiagFixElevated`. Semua runspace dibuat STA (perlu untuk COM: Microsoft.Update.Session, Shell.Application).
- `lib/Report.ps1`: `Save-DiagReport` (HTML mandiri + JSON `-Depth 6`, UTF-8 tanpa BOM), `Write-DiagTextFile`,
  `Write-DiagTextFileNew` (CreateNew).
- `tools/Install-ITDiag.ps1`: salin ke Program Files, `icacls /setowner *S-1-5-32-544` lalu `/reset`, verifikasi
  `Test-DiagInstallSecure`, shortcut "Diagnosa PC" di Public Desktop, `-Uninstall`. Tujuan wajib di dalam Program Files.
- GUI DPI-aware: `SetProcessDPIAware` (Add-Type) sebelum form dibuat; semua ukuran pixel lewat `Px n`
  (`AutoScaleMode = None`). Kontrol/ukuran baru di GUI WAJIB memakai `Px`.
- `checks/NN-Nama.ps1`: satu file berisi satu hashtable `@{ Id; Name; TimeoutSec; RequiresAdmin; Script = { param($Config) ... } }`.
  Ditemukan otomatis, urut nama file.
- `fixes/Nama.ps1`: `@{ Id; Name; Description; RequiresAdmin; TimeoutSec; Script = { param($Config) ...; New-FixResult } }`.

### Kontrak hasil
`New-CheckResult` → `Id, Name, Status (OK|WARN|FAIL|SKIP), Message, Advice, Data, FixIds, DurationMs`.
`New-FixResult` → `Id, Name, Success, Message, Data, DurationMs`.
Id/Name/DurationMs diisi engine. Status keseluruhan = terburuk; SKIP tidak memperburuk.

## Konvensi file
- `.ps1`: **UTF-8 with BOM + CRLF**. `.cmd`, `.json`, `.md`: CRLF.
  Pengembangan dilakukan dari WSL, jadi setelah menulis/mengedit file, konversi:
  `perl -pi -e 's/\r?\n/\r\n/' <file>` (dan tambahkan BOM untuk .ps1 baru).
- Jangan memakai karakter non-ASCII di string yang tampil di konsol.
- Tanggal di objek run disimpan sebagai string ISO (PS 5.1 `ConvertTo-Json` membuat `\/Date()\/`).

## Pelajaran yang sudah ditemukan
- Di PS 5.1, `$PSScriptRoot` **kosong** saat dipakai sebagai default di `param()` dengan `-File`,
  jadi default diisi setelah `param()`.
- UNC ke server mati bisa menahan thread SMB ~25 detik, dan proses tidak bisa exit walau timeout
  kita sudah lewat. Solusi: cek TCP 445 dulu dengan `TcpClient` + timeout sebelum menyentuh UNC.
  Relevan untuk 04-DriveMapping (fitur salin ke share yang dulu memakainya sudah dihapus).
- Runspace yang timeout tidak di-Dispose (Dispose bisa ikut menunggu).
- `powershell.exe -File x.ps1 -Only A,B` mengirim "A,B" sebagai SATU string, jadi dipecah manual di ITDiag.ps1.
- Adapter virtual (VMware, vEthernet WSL) berstatus terhubung dan `PhysicalAdapter=True`, sehingga
  properti itu tidak bisa dipakai. Adapter utama = yang punya default gateway; virtual dikenali dari pola nama.
- 03-Connectivity menilai hasil bersama-sama (akar masalah dulu). Gateway yang tidak membalas ping
  bukan masalah selama server & internet terjangkau. Ping memakai gateway AKTUAL PC; config Gateway dipakai 02-Network untuk membandingkan.
- Penanda "di jaringan kantor" = file server + domain, BUKAN gateway (gateway hotspot juga membalas ping).
- PowerShell meng-adapt `DirectoryEntry`: atribut LDAP jadi properti, sehingga properti .NET harus via `.psbase`
  (`$de.psbase.Properties`, `$de.psbase.RefreshCache()`). Bind DirectoryEntry gagal secara DIAM; panggil RefreshCache.
- Atribut constructed (`msDS-UserPasswordExpiryTimeComputed`, `msDS-User-Account-Control-Computed`) diambil
  dengan DirectorySearcher SearchScope=Base pada DN user (hasilnya Int64, bukan COM IADsLargeInteger).
- `TcpClient.BeginConnect` + `WaitOne()` = True juga saat koneksi GAGAL; wajib `EndConnect()` untuk tahu hasilnya.
- Riwayat WU (COM) berisi update aplikasi/driver (mis. WSL). Patch Windows = judul ber-KB, dikurangi KB non-patch
  (KB890830 MSRT, KB2267602/KB915597/KB4052623 Defender). `Get-HotFix` sendiri tidak lengkap.
- `@($null)` = array berisi 1 null: `New-CheckResult` menyaring FixId kosong.
- Hasil 1 elemen yang berupa array "dibuka" PowerShell; untuk daftar pasangan pakai ArrayList eksplisit.
- `DrawToBitmap` tidak menggambar isi RichTextBox; screenshot uji pakai `CopyFromScreen` (posisi bisa bergeser
  di layar dengan skala DPI karena proses tidak DPI-aware; hanya memengaruhi alat uji).
- Tidak butuh admin (sudah dites): `ipconfig /flushdns`, `ipconfig /renew`, riwayat WU via COM, SecurityCenter2,
  Get-PhysicalDisk, Get-WinEvent System. Butuh admin: `Repair-WindowsImage`, `Get-StorageReliabilityCounter`, `sfc`.
- ACL: `FileSystemRights` bisa berisi bit generic (0x10000000 ALL, 0x40000000 WRITE) yang tidak bernama di enum;
  bandingkan sebagai int. ACE `InheritOnly` (mis. CREATOR OWNER) tidak berlaku pada objek itu sendiri.
  Copy-Item sebagai admin menjadikan admin itu owner -> installer wajib `/setowner` + `/reset`.
- Counter `Get-Counter` namanya mengikuti bahasa Windows; pakai WMI `Win32_PerfFormattedData_*` (nama tetap).
  `PerfProc_Process` per proses berskala per core (bagi `ProcessorCount`); chrome muncul sebagai `chrome#N` (dikelompokkan).
- Status startup ada di `Explorer\StartupApproved\Run|Run32|StartupFolder` (HKCU/HKLM): byte pertama 2/6 = aktif.
- Proses tidak DPI-aware melihat DPI 96 walau layar 125%; setelah `SetProcessDPIAware` screenshot uji tidak bergeser lagi.
  `DataGridView.ColumnHeadersHeight` tidak ikut skala, set manual.
- PC kantor memakai Kaspersky; Defender pasif (RTP=False, SigAge 65535). Untuk status antivirus pakai
  `root/SecurityCenter2 AntiVirusProduct`, bukan `Get-MpComputerStatus`.

## Verifikasi (dari WSL)
`/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe` tersedia.
- Cek sintaks: `[System.Management.Automation.Language.Parser]::ParseFile(...)`
- Jalankan: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File <ITDiag.ps1 path Windows> -NoOpen -NoPause`
- Tes negatif pakai `-ChecksPath`/`-ConfigPath` ke folder scratchpad (dummy timeout/throw/rusak/admin).
- Fix aman untuk dites: `-Fix FlushDns -Yes`, `-Fix ClearPrintQueue -Yes`. JANGAN menjalankan RestartPC/RenewIp/
  CleanTemp di laptop user tanpa izin (uji pembatalan: `echo N | ... -Fix RestartPC`).
- GUI: `powershell.exe -STA -File ITDiag-GUI.ps1 -AutoRun -ScreenshotPath C:\...\gui-test.png`, lalu baca PNG-nya.

## Status tahapan
- [x] **Tahap 1**: config, kerangka, 01-SystemInfo, 06-DiskSpace, README, CLAUDE.md. Sudah dites user di PC kantor: lancar.
- [x] **Tahap 2**: 02-Network + 03-Connectivity (helper `Invoke-DiagPing`, `Invoke-DiagResolve`, `Select-DiagIPv4` di Core.ps1).
      Dites user: Wi-Fi putus dan hotspot HP hasilnya sesuai. Jalur APIPA (169.254.x.x) BELUM pernah dites nyata.
- [x] **Tahap 3** (sebagian): 05-ADAccount (ADSI: RootDSE -> subtree search -> base search untuk atribut constructed)
      + 07-Printer (Spooler, Get-Printer, ping host port TCP/IP, job macet, default printer virtual).
      Jalur "DC tidak terjangkau" (hotspot) dan jalur di kantor (expiry password terbaca benar) sudah dites di dev.
- [x] **Tahap 4 / v0.2.0**: kesehatan Windows (08-WindowsUpdate, 09-Antivirus, 10-DiskHealth, 11-Stability,
      12-SystemFiles [admin]), 10 fix aman di `fixes/`, GUI WinForms. Dites di dev sebagai user biasa.
      BELUM dites: jalur UAC (RestartSpooler/RunSfc dari user biasa), ChangePassword (Shell.WindowsSecurity()
      mungkin hanya bekerja di sesi RDP; ada fallback instruksi Ctrl+Alt+Del), GUI & check admin saat Run as admin.
- [x] **v0.3.0** (hasil review): guard UAC + installer Program Files, GUI DPI-aware, 13-Performance (CPU/disk WMI,
      startup, crash aplikasi) + fix OpenStartupApps. Dites di dev sebagai user biasa: guard menolak dari E:\ tanpa UAC,
      kontrol positif Program Files Secure=True, ResultPath existing tidak tertimpa, GUI 125% tajam.
      BELUM dites (perlu admin): installer, UAC dari Program Files, Run as admin dari Program Files.
- [ ] 04-DriveMapping (lihat "Keputusan tertunda" di bawah)
- [ ] Mode remote (`Invoke-Command`): user TIDAK memilihnya saat ditawarkan. Jangan dibuat sebelum diminta.

## Ide yang ditawarkan tapi BELUM dipilih user
Salin ringkasan ke clipboard + kode masalah (NET-01), pemisahan collect/evaluate + Pester 3.4 / skrip uji regresi,
retensi laporan & log lokal (sudah 70 laporan di dev), kesehatan domain (`nltest /sc_query`, selisih jam
`w32tm /stripchart`, error GPO di System log: 6 dalam 7 hari di dev), keamanan dasar (firewall, user admin lokal,
hosts, BitLocker [admin], aktivasi), proxy WinINET. Pending reboot sudah masuk 08-WindowsUpdate. Tanyakan dulu sebelum mengerjakan.

## Keputusan tertunda
- **Drive mapping BERBEDA PER USER** (bukan hanya per bagian). User punya list-nya, tetapi
  cara mapping dipasang (GPO Drive Maps / logon script / manual) dan format list-nya belum diketahui.
  User minta ditunda ("drive pikir nanti"). `DriveMappings` di config.json sengaja kosong.
  Opsi yang sudah dijelaskan: (A) file `drive-mappings.csv` (Username,Letter,Path) yang dirujuk dari
  config; (B) baca aturan GPP Drive Maps yang tersimpan di PC user (hanya jika mapping lewat GPO).
  Jangan buat 04-DriveMapping sebelum ini diputuskan. Kalau tetap dibuat, daftar kosong harus menghasilkan SKIP.
