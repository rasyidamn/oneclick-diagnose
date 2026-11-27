# Perbaikan: nyalakan ulang layanan Print Spooler. PERLU ADMIN.
@{
    Id            = 'RestartSpooler'
    Name          = 'Nyalakan ulang layanan printer'
    Description   = 'Menyalakan ulang layanan Print Spooler Windows. Pencetakan yang sedang berjalan bisa terhenti. Memerlukan hak admin.'
    RequiresAdmin = $true
    TimeoutSec    = 60
    Script        = {
        param($Config)
        $svc = Get-Service -Name Spooler -ErrorAction Stop
        if ([string]$svc.StartType -eq 'Disabled') {
            # Sengaja TIDAK diubah: bisa jadi dinonaktifkan oleh kebijakan keamanan (mis. mitigasi PrintNightmare).
            return New-FixResult -Success $false -Message 'Layanan Print Spooler dinonaktifkan (Disabled). Tidak diubah otomatis karena bisa jadi disengaja oleh kebijakan IT.'
        }
        Restart-Service -Name Spooler -Force -ErrorAction Stop
        (Get-Service -Name Spooler).WaitForStatus('Running', [TimeSpan]::FromSeconds(20))
        New-FixResult -Success $true -Message 'Layanan Print Spooler berhasil dinyalakan ulang.'
    }
}
