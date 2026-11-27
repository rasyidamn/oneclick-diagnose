# Perbaikan: hapus file sementara milik user. Tidak perlu admin.
@{
    Id            = 'CleanTemp'
    Name          = 'Hapus file sementara'
    Description   = 'Menghapus file sementara (folder TEMP Anda) yang berumur lebih dari 2 hari. Dokumen, Downloads, Desktop, dan Recycle Bin TIDAK disentuh. File yang sedang dipakai dilewati.'
    RequiresAdmin = $false
    TimeoutSec    = 120
    Script        = {
        param($Config)
        $temp = [System.IO.Path]::GetTempPath()
        # Pengaman: hanya jalan jika folder TEMP berada di profil user.
        if (-not $temp -or $temp -notmatch '\\AppData\\Local\\Temp') {
            return New-FixResult -Success $false -Message "Lokasi folder TEMP tidak biasa ($temp); dibatalkan demi keamanan."
        }
        $driveBefore = (Get-PSDrive -Name ($env:SystemDrive.TrimEnd(':'))).Free
        $cutoff = (Get-Date).AddDays(-2)
        $count = 0
        Get-ChildItem -LiteralPath $temp -Recurse -Force -File -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt $cutoff } |
            ForEach-Object {
                try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop; $count++ } catch { }
            }
        # Folder kosong yang tersisa ikut dirapikan (dari yang terdalam).
        Get-ChildItem -LiteralPath $temp -Recurse -Force -Directory -ErrorAction SilentlyContinue |
            Sort-Object { $_.FullName.Length } -Descending |
            ForEach-Object { if (-not (Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue } }
        $freed = [math]::Round(((Get-PSDrive -Name ($env:SystemDrive.TrimEnd(':'))).Free - $driveBefore) / 1MB)
        if ($freed -lt 0) { $freed = 0 }
        New-FixResult -Success $true -Message "$count file sementara dihapus, sekitar $freed MB ruang kosong bertambah."
    }
}
