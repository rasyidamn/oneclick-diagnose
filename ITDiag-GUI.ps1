<#
.SYNOPSIS
    ITDiag - versi GUI (WinForms) dengan satu tombol "Mulai Diagnosa".

.DESCRIPTION
    Memakai engine yang sama dengan ITDiag.ps1 (lib\*.ps1, checks\, fixes\).
    Pengecekan berjalan di runspace latar belakang supaya jendela tidak macet
    ("Not Responding"); hasilnya dikirim lewat antrian dan dibaca oleh Timer.

.PARAMETER ConfigPath
    Lokasi config.json. Default: config.json di folder script.

.PARAMETER AutoRun
    Langsung mulai diagnosa saat jendela terbuka.

.PARAMETER ScreenshotPath
    (Untuk pengujian) simpan gambar jendela ke file PNG ini setelah diagnosa
    selesai, lalu tutup jendela. Dipakai bersama -AutoRun.
#>
[CmdletBinding()]
param(
    [string]$ConfigPath,
    [switch]$AutoRun,
    [string]$ScreenshotPath
)

$scriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ConfigPath) { $ConfigPath = Join-Path $scriptRoot 'config.json' }
$corePath    = Join-Path $scriptRoot 'lib\Core.ps1'
$entryScript = Join-Path $scriptRoot 'ITDiag.ps1'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# --- Tampilan tajam di layar dengan skala 125%/150% (DPI) --------------------
# Tanpa ini Windows "memperbesar" jendela seperti gambar, sehingga teks buram.
# SetProcessDPIAware harus dipanggil SEBELUM jendela apa pun dibuat. Add-Type
# memakai compiler .NET bawaan Windows (tidak ada yang diinstal). Jika gagal
# (mis. diblokir antivirus), GUI tetap jalan seperti biasa.
try {
    Add-Type -Namespace ITDiag -Name Dpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();' -ErrorAction Stop
    [void][ITDiag.Dpi]::SetProcessDPIAware()
}
catch { }
$g = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
$script:dpiScale = $g.DpiX / 96.0
$g.Dispose()
# Px = ukuran yang dirancang untuk layar 100% (96 DPI), disesuaikan dengan skala layar.
# Font memakai satuan point sehingga otomatis ikut skala.
function Px([int]$n) { return [int][math]::Round($n * $script:dpiScale) }

[System.Windows.Forms.Application]::EnableVisualStyles()

. $corePath
. (Join-Path $scriptRoot 'lib\Engine.ps1')
. (Join-Path $scriptRoot 'lib\Report.ps1')

function Show-Message([string]$Text, [string]$Icon = 'Information', [string]$Buttons = 'OK') {
    return [System.Windows.Forms.MessageBox]::Show($Text, 'ITDiag', $Buttons, $Icon)
}

# -----------------------------------------------------------------------------
# Persiapan: folder kerja, config, daftar perbaikan
# -----------------------------------------------------------------------------
try {
    $paths  = Initialize-DiagEnvironment
    Write-DiagLog -Message "===== ITDiag GUI v$script:DiagToolVersion dibuka (user: $env:USERNAME, admin: $(Test-IsAdmin)) ====="
    $null   = Get-DiagConfig -Path $ConfigPath      # validasi config sejak awal
    $fixes  = @(Get-DiagFix -FixesPath (Join-Path $scriptRoot 'fixes'))
    $fixById = @{}
    foreach ($f in $fixes) { $fixById[$f.Id] = $f }
    $isAdmin = Test-IsAdmin

    # Jaring pengaman: jangan berjalan dengan hak admin jika file ITDiag bisa diubah user biasa.
    if ($isAdmin) {
        $security = Test-DiagInstallSecure -Root $scriptRoot
        if (-not $security.Secure) {
            Write-DiagLog -Level WARN -Message ("GUI ditolak berjalan sebagai admin: lokasi tidak aman:`r`n    " + ($security.Problems -join "`r`n    "))
            [void](Show-Message ("Demi keamanan, ITDiag tidak mau berjalan dengan hak admin dari lokasi ini:`n{0}`n`nFile di lokasi ini bisa diubah oleh user biasa. Pasang dengan tools\Install-ITDiag.ps1 (ke C:\Program Files\ITDiag), atau jalankan tanpa 'Run as administrator'.`n`nDetail: {1}" -f $scriptRoot, (($security.Problems | Select-Object -First 3) -join "`n")) 'Warning')
            exit 4
        }
    }
}
catch {
    Write-DiagLog -Level ERROR -Message 'GUI gagal dimulai' -ErrorRecord $_
    [void](Show-Message ("ITDiag tidak dapat dimulai.`n`n{0}`n`nHubungi tim IT." -f (Get-DiagErrorMessage $_)) 'Error')
    exit 99
}

# Warna per status: teks (gelap) dan latar baris (muda)
$color = @{
    OK   = [System.Drawing.Color]::FromArgb(26, 127, 55)
    WARN = [System.Drawing.Color]::FromArgb(154, 103, 0)
    FAIL = [System.Drawing.Color]::FromArgb(207, 34, 46)
    SKIP = [System.Drawing.Color]::FromArgb(110, 119, 129)
}
$tint = @{
    OK   = [System.Drawing.Color]::FromArgb(234, 246, 237)
    WARN = [System.Drawing.Color]::FromArgb(255, 246, 219)
    FAIL = [System.Drawing.Color]::FromArgb(253, 232, 232)
    SKIP = [System.Drawing.Color]::FromArgb(243, 244, 246)
}
$fontNormal = New-Object System.Drawing.Font('Segoe UI', 10)
$fontBold   = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
$fontTitle  = New-Object System.Drawing.Font('Segoe UI', 16, [System.Drawing.FontStyle]::Bold)
$fontBanner = New-Object System.Drawing.Font('Segoe UI', 12, [System.Drawing.FontStyle]::Bold)

# -----------------------------------------------------------------------------
# Membangun jendela
# -----------------------------------------------------------------------------
$form = New-Object System.Windows.Forms.Form
$form.Text          = 'ITDiag - Diagnosa PC'
$form.AutoScaleMode = 'None'      # skala diatur manual lewat Px()
$form.Size          = New-Object System.Drawing.Size((Px 1000), (Px 700))
$form.MinimumSize   = New-Object System.Drawing.Size((Px 820), (Px 560))
$form.StartPosition = 'CenterScreen'
$form.Font          = $fontNormal
$form.BackColor     = [System.Drawing.Color]::White

# Tata letak: 5 baris (judul, tombol, ringkasan, tabel+detail, tombol bawah)
$layout = New-Object System.Windows.Forms.TableLayoutPanel
$layout.Dock = 'Fill'
$layout.Padding = New-Object System.Windows.Forms.Padding((Px 14))
$layout.ColumnCount = 1
$layout.RowCount = 5
[void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
[void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
[void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
[void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
[void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
$form.Controls.Add($layout)

# --- Baris 1: judul ----------------------------------------------------------
$header = New-Object System.Windows.Forms.FlowLayoutPanel
$header.FlowDirection = 'TopDown'
$header.AutoSize = $true
$header.Dock = 'Fill'
$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = 'Diagnosa PC'
$lblTitle.Font = $fontTitle
$lblTitle.AutoSize = $true
$lblInfo = New-Object System.Windows.Forms.Label
$lblInfo.AutoSize = $true
$lblInfo.ForeColor = [System.Drawing.Color]::DimGray
$lblInfo.Text = 'PC: {0}    User: {1}    Mode: {2}' -f $env:COMPUTERNAME,
    [System.Security.Principal.WindowsIdentity]::GetCurrent().Name,
    $(if ($isAdmin) { 'ADMIN (semua pengecekan dijalankan)' } else { 'user biasa (pengecekan khusus admin dilewati)' })
$header.Controls.AddRange(@($lblTitle, $lblInfo))
$layout.Controls.Add($header, 0, 0)

# --- Baris 2: tombol utama + progres -----------------------------------------
$actions = New-Object System.Windows.Forms.FlowLayoutPanel
$actions.AutoSize = $true
$actions.Dock = 'Fill'
$actions.Padding = New-Object System.Windows.Forms.Padding(0, (Px 10), 0, (Px 6))
$btnRun = New-Object System.Windows.Forms.Button
$btnRun.Text = 'Mulai Diagnosa'
$btnRun.Font = $fontBanner
$btnRun.Size = New-Object System.Drawing.Size((Px 220), (Px 46))
$btnRun.BackColor = [System.Drawing.Color]::FromArgb(9, 105, 218)
$btnRun.ForeColor = [System.Drawing.Color]::White
$btnRun.FlatStyle = 'Flat'
$progress = New-Object System.Windows.Forms.ProgressBar
$progress.Size = New-Object System.Drawing.Size((Px 300), (Px 22))
$progress.Margin = New-Object System.Windows.Forms.Padding((Px 16), (Px 13), (Px 6), 0)
$lblProgress = New-Object System.Windows.Forms.Label
$lblProgress.AutoSize = $true
$lblProgress.Margin = New-Object System.Windows.Forms.Padding((Px 6), (Px 15), 0, 0)
$lblProgress.Text = 'Tekan "Mulai Diagnosa" untuk memeriksa PC Anda.'
$actions.Controls.AddRange(@($btnRun, $progress, $lblProgress))
$layout.Controls.Add($actions, 0, 1)

# --- Baris 3: banner ringkasan -----------------------------------------------
$lblSummary = New-Object System.Windows.Forms.Label
$lblSummary.Dock = 'Fill'
$lblSummary.AutoSize = $false
$lblSummary.Height = Px 40
$lblSummary.Font = $fontBanner
$lblSummary.ForeColor = [System.Drawing.Color]::White
$lblSummary.TextAlign = 'MiddleLeft'
$lblSummary.Padding = New-Object System.Windows.Forms.Padding((Px 12), 0, 0, 0)
$lblSummary.Visible = $false
$layout.Controls.Add($lblSummary, 0, 2)

# --- Baris 4: tabel hasil (atas) + detail (bawah) ----------------------------
$split = New-Object System.Windows.Forms.SplitContainer
$split.Dock = 'Fill'
$split.Orientation = 'Horizontal'
$layout.Controls.Add($split, 0, 3)

$grid = New-Object System.Windows.Forms.DataGridView
$grid.Dock = 'Fill'
$grid.ReadOnly = $true
$grid.AllowUserToAddRows = $false
$grid.AllowUserToDeleteRows = $false
$grid.AllowUserToResizeRows = $false
$grid.RowHeadersVisible = $false
$grid.SelectionMode = 'FullRowSelect'
$grid.MultiSelect = $false
$grid.BackgroundColor = [System.Drawing.Color]::White
$grid.BorderStyle = 'FixedSingle'
$grid.AutoSizeColumnsMode = 'Fill'
$grid.ColumnHeadersDefaultCellStyle.Font = $fontBold
$grid.EnableHeadersVisualStyles = $false
$grid.ColumnHeadersDefaultCellStyle.BackColor = [System.Drawing.Color]::FromArgb(234, 238, 242)
$grid.DefaultCellStyle.SelectionBackColor = [System.Drawing.Color]::FromArgb(210, 228, 250)
$grid.DefaultCellStyle.SelectionForeColor = [System.Drawing.Color]::Black
$grid.RowTemplate.Height = Px 28
# Tinggi judul kolom default 23 px tetap (tidak ikut skala DPI), jadi diatur manual.
$grid.ColumnHeadersHeightSizeMode = 'DisableResizing'
$grid.ColumnHeadersHeight = Px 30
[void]$grid.Columns.Add('Status', 'Status')
[void]$grid.Columns.Add('Name', 'Pengecekan')
[void]$grid.Columns.Add('Message', 'Hasil')
$grid.Columns['Status'].FillWeight = 12
$grid.Columns['Name'].FillWeight = 42
$grid.Columns['Message'].FillWeight = 100
$split.Panel1.Controls.Add($grid)

$detailBox = New-Object System.Windows.Forms.GroupBox
$detailBox.Text = 'Detail'
$detailBox.Dock = 'Fill'
$rtb = New-Object System.Windows.Forms.RichTextBox
$rtb.Dock = 'Fill'
$rtb.ReadOnly = $true
$rtb.BorderStyle = 'None'
$rtb.BackColor = [System.Drawing.Color]::White
$rtb.Text = 'Pilih salah satu baris di atas untuk melihat penjelasan dan saran.'
$fixPanel = New-Object System.Windows.Forms.FlowLayoutPanel
$fixPanel.Dock = 'Bottom'
$fixPanel.AutoSize = $true
$fixPanel.Padding = New-Object System.Windows.Forms.Padding(0, (Px 6), 0, 0)
$detailBox.Controls.Add($rtb)
$detailBox.Controls.Add($fixPanel)
$split.Panel2.Controls.Add($detailBox)

# --- Baris 5: tombol bawah ---------------------------------------------------
$bottom = New-Object System.Windows.Forms.FlowLayoutPanel
$bottom.FlowDirection = 'RightToLeft'
$bottom.AutoSize = $true
$bottom.Dock = 'Fill'
$bottom.Padding = New-Object System.Windows.Forms.Padding(0, (Px 8), 0, 0)
function New-Button([string]$Text, [int]$Width = 150) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.Size = New-Object System.Drawing.Size((Px $Width), (Px 34))
    return $b
}
$btnClose      = New-Button 'Tutup' 110
$btnFolder     = New-Button 'Buka Folder Laporan' 180
$btnReport     = New-Button 'Buka Laporan' 140
$btnOtherFixes = New-Button 'Perbaikan Lain...' 160
$btnReport.Enabled = $false
$bottom.Controls.AddRange(@($btnClose, $btnFolder, $btnReport, $btnOtherFixes))
$layout.Controls.Add($bottom, 0, 4)

# Menu "Perbaikan Lain": semua perbaikan, untuk IT
$fixMenu = New-Object System.Windows.Forms.ContextMenuStrip
foreach ($f in $fixes) {
    $item = $fixMenu.Items.Add($f.Name + $(if ($f.RequiresAdmin) { '  (perlu admin)' } else { '' }))
    $item.Tag = $f.Id
    $item.Add_Click({ param($s, $e) Invoke-GuiFix $fixById[[string]$s.Tag] })
}

# -----------------------------------------------------------------------------
# State bersama dengan runspace latar belakang
# -----------------------------------------------------------------------------
# Hashtable "Synchronized" aman diakses dari dua thread sekaligus.
$sync = [hashtable]::Synchronized(@{})
$script:diagJob = $null
$script:fixJob  = $null
$script:lastFiles = $null

function Start-Background([scriptblock]$Script, [object[]]$Arguments) {
    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = [System.Threading.ApartmentState]::STA
    $rs.Open()
    $rs.SessionStateProxy.SetVariable('sync', $sync)
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($Script.ToString())
    foreach ($a in $Arguments) { [void]$ps.AddArgument($a) }
    return @{ PS = $ps; RS = $rs; Async = $ps.BeginInvoke() }
}

function Stop-Background($Job) {
    if (-not $Job) { return $null }
    $out = $null
    try { $out = $Job.PS.EndInvoke($Job.Async) } catch { Write-DiagLog -Level ERROR -Message 'Background error' -ErrorRecord $_ }
    $Job.PS.Dispose()
    $Job.RS.Dispose()
    return $out
}

# Dijalankan DI RUNSPACE LATAR BELAKANG (bukan thread jendela).
$diagScript = {
    param($Root, $ConfigPath)
    try {
        . (Join-Path $Root 'lib\Core.ps1')
        . (Join-Path $Root 'lib\Engine.ps1')
        . (Join-Path $Root 'lib\Report.ps1')
        $paths = Initialize-DiagEnvironment
        $cfg = Get-DiagConfig -Path $ConfigPath
        $onStart = { param($c) $sync.Queue.Enqueue(@{ Type = 'start'; Name = $c.Name }) }
        $onDone  = { param($c, $r) $sync.Queue.Enqueue(@{ Type = 'done'; Result = $r }) }
        $run = Invoke-DiagRun -Config $cfg -ChecksPath (Join-Path $Root 'checks') `
            -CorePath (Join-Path $Root 'lib\Core.ps1') -OnCheckStart $onStart -OnCheckDone $onDone
        $sync.Files = Save-DiagReport -Run $run -Directory $paths.Reports
        $sync.Run = $run
        Write-DiagLog -Message "GUI: diagnosa selesai, status $($run.Overall)"
    }
    catch {
        $sync.Error = $_.Exception.Message
        try { Write-DiagLog -Level ERROR -Message 'GUI: diagnosa gagal' -ErrorRecord $_ } catch { }
    }
    finally {
        $sync.Done = $true
    }
}

$fixScript = {
    param($Root, $ConfigPath, $FixId, $Elevate, $EntryScript)
    try {
        . (Join-Path $Root 'lib\Core.ps1')
        . (Join-Path $Root 'lib\Engine.ps1')
        . (Join-Path $Root 'lib\Report.ps1')
        [void](Initialize-DiagEnvironment)
        $cfg = Get-DiagConfig -Path $ConfigPath
        $def = Get-DiagFix -FixesPath (Join-Path $Root 'fixes') | Where-Object { $_.Id -eq $FixId } | Select-Object -First 1
        if ($Elevate) {
            $sync.FixResult = Invoke-DiagFixElevated -Fix $def -EntryScript $EntryScript -ConfigPath $ConfigPath
        }
        else {
            $sync.FixResult = Invoke-DiagFix -Fix $def -Config $cfg -CorePath (Join-Path $Root 'lib\Core.ps1')
        }
    }
    catch {
        $sync.FixResult = [pscustomobject]@{ Success = $false; Message = $_.Exception.Message }
    }
    finally {
        $sync.FixDone = $true
    }
}

# -----------------------------------------------------------------------------
# Logika tampilan
# -----------------------------------------------------------------------------
function Set-Busy([bool]$Busy) {
    $btnRun.Enabled = -not $Busy
    $btnOtherFixes.Enabled = -not $Busy
    foreach ($c in $fixPanel.Controls) { $c.Enabled = -not $Busy }
    $form.Cursor = if ($Busy) { [System.Windows.Forms.Cursors]::AppStarting } else { [System.Windows.Forms.Cursors]::Default }
}

function Add-ResultRow($Result) {
    $i = $grid.Rows.Add($Result.Status, $Result.Name, $Result.Message)
    $row = $grid.Rows[$i]
    $row.Tag = $Result
    $row.DefaultCellStyle.BackColor = $tint[[string]$Result.Status]
    $row.Cells['Status'].Style.ForeColor = $color[[string]$Result.Status]
    $row.Cells['Status'].Style.Font = $fontBold
}

function Add-RtbText([string]$Text, [System.Drawing.Font]$Font = $fontNormal, $Color = [System.Drawing.Color]::Black) {
    $rtb.SelectionStart = $rtb.TextLength
    $rtb.SelectionFont = $Font
    $rtb.SelectionColor = $Color
    $rtb.AppendText($Text)
}

function Show-Detail($Result) {
    $rtb.Clear()
    $fixPanel.Controls.Clear()
    if (-not $Result) { return }

    Add-RtbText ("{0}  -  {1} ({2})`n" -f $Result.Name, $Result.Status, (Get-DiagStatusLabel $Result.Status)) $fontBanner $color[[string]$Result.Status]
    Add-RtbText ("`n{0}`n" -f $Result.Message)
    if ($Result.Advice) {
        Add-RtbText "`nSaran: " $fontBold
        Add-RtbText ("{0}`n" -f $Result.Advice)
    }
    if ($Result.Data) {
        Add-RtbText "`nDetail teknis (untuk IT):`n" $fontBold ([System.Drawing.Color]::DimGray)
        # ArrayList eksplisit: jika hanya ada SATU pasangan, PowerShell akan "membuka"
        # array @(key, value) dan loop berjalan per elemen, bukan per pasangan.
        $pairs = New-Object System.Collections.ArrayList
        if ($Result.Data -is [System.Collections.IDictionary]) {
            foreach ($k in $Result.Data.Keys) { [void]$pairs.Add(@($k, $Result.Data[$k])) }
        }
        else {
            foreach ($prop in $Result.Data.PSObject.Properties) { [void]$pairs.Add(@($prop.Name, $prop.Value)) }
        }
        foreach ($p in $pairs) {
            Add-RtbText ("  {0}: {1}`n" -f $p[0], (Format-DiagValue $p[1])) $fontNormal ([System.Drawing.Color]::DimGray)
        }
    }
    $rtb.SelectionStart = 0
    $rtb.ScrollToCaret()

    # Tombol perbaikan yang relevan untuk hasil ini
    foreach ($id in @($Result.FixIds)) {
        if (-not $id -or -not $fixById.ContainsKey([string]$id)) { continue }
        $f = $fixById[[string]$id]
        $b = New-Object System.Windows.Forms.Button
        $b.Text = 'Perbaiki: ' + $f.Name + $(if ($f.RequiresAdmin -and -not $isAdmin) { ' (perlu admin)' } else { '' })
        $b.AutoSize = $true
        $b.Height = Px 34
        $b.Tag = $f.Id
        $b.BackColor = [System.Drawing.Color]::FromArgb(234, 246, 237)
        $b.Add_Click({ param($s, $e) Invoke-GuiFix $fixById[[string]$s.Tag] })
        $fixPanel.Controls.Add($b)
    }
}

function Start-Diagnosis {
    $grid.Rows.Clear()
    Show-Detail $null
    $rtb.Text = 'Sedang memeriksa...'
    $lblSummary.Visible = $false
    $btnReport.Enabled = $false
    $progress.Value = 0
    $progress.Maximum = [Math]::Max(1, @(Get-ChildItem -LiteralPath (Join-Path $scriptRoot 'checks') -Filter '*.ps1' -File).Count)
    $lblProgress.Text = 'Memulai...'
    Set-Busy $true

    $sync.Queue = [System.Collections.Queue]::Synchronized((New-Object System.Collections.Queue))
    $sync.Done = $false
    $sync.Error = $null
    $sync.Run = $null
    $sync.Files = $null
    $script:diagJob = Start-Background $diagScript @($scriptRoot, $ConfigPath)
    $diagTimer.Start()
}

function Receive-Progress {
    while ($sync.Queue.Count -gt 0) {
        $m = $sync.Queue.Dequeue()
        if ($m.Type -eq 'start') {
            $lblProgress.Text = "Memeriksa: $($m.Name)..."
        }
        else {
            Add-ResultRow $m.Result
            if ($progress.Value -lt $progress.Maximum) { $progress.Value++ }
        }
    }
}

function Complete-Diagnosis {
    $diagTimer.Stop()
    Receive-Progress          # ambil sisa antrian (bisa masuk tepat sebelum Done)
    [void](Stop-Background $script:diagJob)
    $script:diagJob = $null
    Set-Busy $false
    $progress.Value = $progress.Maximum

    if ($sync.Error) {
        $lblProgress.Text = 'Diagnosa gagal.'
        [void](Show-Message ("Diagnosa gagal: {0}`n`nLog: {1}" -f $sync.Error, $script:DiagLogFile) 'Error')
        return
    }

    $run = $sync.Run
    $script:lastFiles = $sync.Files
    $btnReport.Enabled = $true
    $lblProgress.Text = 'Selesai dalam {0} detik. Laporan tersimpan.' -f $run.DurationSec
    $lblSummary.Text = '{0}   (OK {1}  |  Perhatian {2}  |  Bermasalah {3}  |  Dilewati {4})' -f `
        $script:DiagHeadline[[string]$run.Overall], $run.Counts.OK, $run.Counts.WARN, $run.Counts.FAIL, $run.Counts.SKIP
    $lblSummary.BackColor = $color[[string]$run.Overall]
    $lblSummary.Visible = $true

    # Pilih otomatis baris bermasalah pertama (FAIL dulu, lalu WARN)
    $target = $null
    foreach ($s in @('FAIL', 'WARN')) {
        foreach ($row in $grid.Rows) { if (-not $target -and $row.Tag.Status -eq $s) { $target = $row } }
    }
    if (-not $target -and $grid.Rows.Count) { $target = $grid.Rows[0] }
    if ($target) {
        $grid.ClearSelection()
        $target.Selected = $true
        $grid.CurrentCell = $target.Cells[0]
        Show-Detail $target.Tag
    }

    if ($ScreenshotPath) { $screenshotTimer.Start() }
}

function Invoke-GuiFix($Fix) {
    if (-not $Fix -or $script:fixJob -or $script:diagJob) { return }
    $elevate = $Fix.RequiresAdmin -and -not $isAdmin
    $text = "{0}`n`n{1}" -f $Fix.Name, $Fix.Description
    if ($elevate) { $text += "`n`nPerbaikan ini memerlukan hak admin. Windows akan meminta izin (UAC); jika Anda bukan admin, minta tim IT memasukkan password admin." }
    $text += "`n`nLanjutkan?"
    if ((Show-Message $text 'Question' 'YesNo') -ne 'Yes') { return }

    Set-Busy $true
    $lblProgress.Text = "Menjalankan perbaikan: $($Fix.Name)..."
    $sync.FixDone = $false
    $sync.FixResult = $null
    $script:fixJob = Start-Background $fixScript @($scriptRoot, $ConfigPath, $Fix.Id, $elevate, $entryScript)
    $fixTimer.Start()
}

function Complete-Fix {
    $fixTimer.Stop()
    [void](Stop-Background $script:fixJob)
    $script:fixJob = $null
    Set-Busy $false
    $r = $sync.FixResult
    $ok = $r -and $r.Success
    $lblProgress.Text = if ($ok) { 'Perbaikan berhasil.' } else { 'Perbaikan tidak berhasil.' }
    $msg = if ($r) { [string]$r.Message } else { 'Tidak ada hasil.' }
    $answer = Show-Message ("{0}`n`nJalankan diagnosa ulang untuk memastikan?" -f $msg) $(if ($ok) { 'Information' } else { 'Warning' }) 'YesNo'
    if ($answer -eq 'Yes') { Start-Diagnosis }
}

# -----------------------------------------------------------------------------
# Timer & event
# -----------------------------------------------------------------------------
$diagTimer = New-Object System.Windows.Forms.Timer
$diagTimer.Interval = 150
$diagTimer.Add_Tick({ Receive-Progress; if ($sync.Done) { Complete-Diagnosis } })

$fixTimer = New-Object System.Windows.Forms.Timer
$fixTimer.Interval = 200
$fixTimer.Add_Tick({ if ($sync.FixDone) { Complete-Fix } })

# Tangkapan layar untuk pengujian (-ScreenshotPath), lalu tutup.
$screenshotTimer = New-Object System.Windows.Forms.Timer
$screenshotTimer.Interval = 800
$screenshotTimer.Add_Tick({
    $screenshotTimer.Stop()
    try {
        # CopyFromScreen memotret layar sebenarnya (DrawToBitmap tidak bisa menggambar RichTextBox).
        $form.Activate()
        $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($form.Location, [System.Drawing.Point]::Empty, $form.Size)
        $g.Dispose()
        $bmp.Save($ScreenshotPath, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
    }
    catch { Write-DiagLog -Level ERROR -Message 'Screenshot gagal' -ErrorRecord $_ }
    $form.Close()
})

$btnRun.Add_Click({ Start-Diagnosis })
$btnClose.Add_Click({ $form.Close() })
$btnReport.Add_Click({ if ($script:lastFiles) { Start-Process -FilePath $script:lastFiles.Html } })
$btnFolder.Add_Click({ Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$($paths.Reports)`"" })
$btnOtherFixes.Add_Click({ $fixMenu.Show($btnOtherFixes, (New-Object System.Drawing.Point(0, $btnOtherFixes.Height))) })
$grid.Add_SelectionChanged({
    if ($grid.SelectedRows.Count -gt 0 -and -not $script:diagJob) { Show-Detail $grid.SelectedRows[0].Tag }
})
$form.Add_Shown({
    $split.SplitterDistance = [int]($split.Height * 0.55)
    if ($AutoRun) { Start-Diagnosis }
})

try {
    [void]$form.ShowDialog()
}
catch {
    Write-DiagLog -Level ERROR -Message 'GUI error' -ErrorRecord $_
    [void](Show-Message ("Terjadi kesalahan: {0}" -f (Get-DiagErrorMessage $_)) 'Error')
}
finally {
    $diagTimer.Stop(); $fixTimer.Stop()
    Write-DiagLog -Message 'GUI ditutup'
}
# Pastikan proses benar-benar selesai walau masih ada runspace latar belakang.
[System.Environment]::Exit(0)
