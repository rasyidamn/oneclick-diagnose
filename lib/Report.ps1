# =============================================================================
# lib/Report.ps1 - Membuat laporan HTML + JSON (disimpan LOKAL saja)
# =============================================================================

$script:DiagStatusInfo = @{
    'OK'   = @{ Label = 'Baik';      Color = '#1a7f37'; Console = 'Green' }
    'WARN' = @{ Label = 'Perhatian'; Color = '#9a6700'; Console = 'Yellow' }
    'FAIL' = @{ Label = 'Bermasalah'; Color = '#cf222e'; Console = 'Red' }
    'SKIP' = @{ Label = 'Dilewati';  Color = '#6e7781'; Console = 'DarkGray' }
}

$script:DiagHeadline = @{
    'OK'   = 'Semua pengecekan baik'
    'WARN' = 'Ada hal yang perlu diperhatikan'
    'FAIL' = 'Ditemukan masalah'
    'SKIP' = 'Tidak ada pengecekan yang dijalankan'
}

function Get-DiagStatusColor {
    param([string]$Status)
    if ($script:DiagStatusInfo.ContainsKey($Status)) { return $script:DiagStatusInfo[$Status].Console }
    return 'White'
}

function Get-DiagStatusLabel {
    param([string]$Status)
    if ($script:DiagStatusInfo.ContainsKey($Status)) { return $script:DiagStatusInfo[$Status].Label }
    return $Status
}

# -----------------------------------------------------------------------------
# Menyimpan file laporan
# -----------------------------------------------------------------------------
function Write-DiagTextFile {
    # UTF-8 TANPA BOM: aman dibaca browser, Python, Excel Power Query, dll.
    param([string]$Path, [string]$Text)
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $utf8NoBom)
}

function Write-DiagTextFileNew {
    <#
    .SYNOPSIS
    Seperti Write-DiagTextFile, tetapi GAGAL jika file sudah ada (FileMode.CreateNew).
    .DESCRIPTION
    Dipakai proses admin saat menulis hasil perbaikan ke folder milik user biasa:
    jika user/malware sudah menaruh file atau link di path itu (agar admin menimpa
    file lain), penulisan ditolak.
    #>
    param([string]$Path, [string]$Text)
    $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($Text)
    $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try { $fs.Write($bytes, 0, $bytes.Length) } finally { $fs.Dispose() }
}

function Save-DiagReport {
    <#
    .SYNOPSIS
    Menyimpan laporan .html dan .json ke folder lokal. Mengembalikan path keduanya.
    #>
    param(
        [Parameter(Mandatory = $true)]$Run,
        [Parameter(Mandatory = $true)][string]$Directory
    )

    $stamp = ([datetime]$Run.StartedAt).ToString('yyyyMMdd-HHmmss')
    $base  = 'ITDiag_{0}_{1}' -f $Run.ComputerName, $stamp
    $files = [pscustomobject]@{
        Html = Join-Path $Directory "$base.html"
        Json = Join-Path $Directory "$base.json"
    }

    # Depth 6: default ConvertTo-Json di PS 5.1 hanya 2 level, data bersarang akan terpotong.
    Write-DiagTextFile -Path $files.Json -Text ($Run | ConvertTo-Json -Depth 6)
    Write-DiagTextFile -Path $files.Html -Text (ConvertTo-DiagHtml -Run $Run)
    return $files
}

# -----------------------------------------------------------------------------
# HTML
# -----------------------------------------------------------------------------
function ConvertTo-HtmlText {
    # Escape < > & " agar teks apa pun (mis. nama printer aneh) tidak merusak HTML.
    param($Value)
    return [System.Net.WebUtility]::HtmlEncode([string]$Value)
}

function Format-DiagValue {
    # Mengubah nilai Data (bisa array / objek) menjadi teks satu baris.
    param($Value)

    if ($null -eq $Value) { return '' }
    if ($Value -is [string]) { return $Value }
    if ($Value -is [System.Collections.IDictionary]) {
        return (($Value.Keys | ForEach-Object { '{0}={1}' -f $_, (Format-DiagValue $Value[$_]) }) -join ', ')
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        return ((@($Value) | ForEach-Object { Format-DiagValue $_ }) -join '; ')
    }
    if ($Value -is [System.Management.Automation.PSCustomObject]) {
        return (($Value.PSObject.Properties | ForEach-Object { '{0}={1}' -f $_.Name, (Format-DiagValue $_.Value) }) -join ', ')
    }
    return [string]$Value
}

function ConvertTo-DiagHtmlData {
    # Data hasil -> tabel kecil key/value di dalam <details>.
    param($Data)

    if ($null -eq $Data) { return '' }

    $pairs = @()
    if ($Data -is [System.Collections.IDictionary]) {
        foreach ($k in $Data.Keys) { $pairs += , @($k, $Data[$k]) }
    }
    elseif ($Data -is [System.Management.Automation.PSCustomObject]) {
        foreach ($p in $Data.PSObject.Properties) { $pairs += , @($p.Name, $p.Value) }
    }
    else {
        return '<div class="raw">' + (ConvertTo-HtmlText (Format-DiagValue $Data)) + '</div>'
    }

    if ($pairs.Count -eq 0) { return '' }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('<details><summary>Detail teknis</summary><table class="kv">')
    foreach ($pair in $pairs) {
        [void]$sb.AppendFormat('<tr><th>{0}</th><td>{1}</td></tr>',
            (ConvertTo-HtmlText $pair[0]), (ConvertTo-HtmlText (Format-DiagValue $pair[1])))
    }
    [void]$sb.Append('</table></details>')
    return $sb.ToString()
}

function ConvertTo-DiagHtml {
    <#
    .SYNOPSIS
    Membuat satu file HTML mandiri (CSS di dalam file, tanpa internet).
    #>
    param([Parameter(Mandatory = $true)]$Run)

    # Here-string dengan kutip tunggal (@' '@): isi tidak diproses PowerShell,
    # jadi tanda { } dan $ di CSS aman.
    $css = @'
*{box-sizing:border-box}
body{font-family:"Segoe UI",Arial,sans-serif;margin:0;background:#f4f5f7;color:#1f2328;line-height:1.45}
.wrap{max-width:980px;margin:0 auto;padding:24px}
.banner{border-radius:10px;padding:20px 24px;color:#fff}
.banner h1{margin:0 0 4px;font-size:24px}
.banner p{margin:0;opacity:.95}
.meta{display:flex;flex-wrap:wrap;gap:6px 24px;margin:14px 0 0;font-size:14px}
.counts{display:flex;gap:12px;margin:16px 0}
.count{flex:1;background:#fff;border-radius:8px;padding:10px 14px;border-left:6px solid #ccc}
.count b{display:block;font-size:26px}
.todo{background:#fff;border-radius:8px;padding:14px 18px;margin-bottom:18px}
.todo h2,.detail h2{font-size:17px;margin:0 0 8px}
.todo ul{margin:0;padding-left:20px}
.todo li{margin:4px 0}
table.main{width:100%;border-collapse:collapse;background:#fff;border-radius:8px;overflow:hidden}
table.main th,table.main td{padding:10px 12px;border-bottom:1px solid #d8dee4;text-align:left;vertical-align:top}
table.main thead th{background:#eaeef2;font-size:13px}
.badge{display:inline-block;min-width:78px;text-align:center;padding:3px 8px;border-radius:12px;color:#fff;font-weight:600;font-size:12px}
.advice{color:#3d444d;font-size:14px}
details{margin-top:6px}
summary{cursor:pointer;color:#0969da;font-size:13px}
table.kv{border-collapse:collapse;margin-top:6px;font-size:13px}
table.kv th{font-weight:600;padding:2px 12px 2px 0;color:#57606a;white-space:nowrap}
table.kv td{padding:2px 0;word-break:break-word}
.footer{color:#6e7781;font-size:12px;margin-top:18px}
@media print{body{background:#fff}details{display:block}details>*{display:block}}
'@

    $overall = [string]$Run.Overall
    $info    = $script:DiagStatusInfo[$overall]
    $sb      = New-Object System.Text.StringBuilder

    [void]$sb.Append('<!DOCTYPE html><html lang="id"><head><meta charset="utf-8">')
    [void]$sb.AppendFormat('<title>Laporan Diagnosa {0}</title>', (ConvertTo-HtmlText $Run.ComputerName))
    [void]$sb.Append("<style>$css</style></head><body><div class=""wrap"">")

    # --- Banner ringkasan ---------------------------------------------------
    [void]$sb.AppendFormat('<div class="banner" style="background:{0}">', $info.Color)
    [void]$sb.AppendFormat('<h1>{0}</h1>', (ConvertTo-HtmlText $script:DiagHeadline[$overall]))
    [void]$sb.AppendFormat('<p>Status keseluruhan: <b>{0} ({1})</b></p>', $overall, (ConvertTo-HtmlText $info.Label))
    [void]$sb.Append('<div class="meta">')
    [void]$sb.AppendFormat('<span>PC: <b>{0}</b></span>', (ConvertTo-HtmlText $Run.ComputerName))
    [void]$sb.AppendFormat('<span>User: <b>{0}</b></span>', (ConvertTo-HtmlText $Run.UserName))
    [void]$sb.AppendFormat('<span>Waktu: <b>{0}</b></span>', (ConvertTo-HtmlText ($Run.StartedAt -replace 'T', ' ')))
    [void]$sb.AppendFormat('<span>Durasi: {0} detik</span>', $Run.DurationSec)
    [void]$sb.Append('</div></div>')

    # --- Hitungan per status ------------------------------------------------
    [void]$sb.Append('<div class="counts">')
    foreach ($s in @('OK', 'WARN', 'FAIL', 'SKIP')) {
        [void]$sb.AppendFormat('<div class="count" style="border-left-color:{0}"><b>{1}</b>{2} ({3})</div>',
            $script:DiagStatusInfo[$s].Color, $Run.Counts[$s], $s, $script:DiagStatusInfo[$s].Label)
    }
    [void]$sb.Append('</div>')

    # --- Yang perlu ditindaklanjuti (FAIL dulu, lalu WARN) -------------------
    $issues = @($Run.Results | Where-Object { $_.Status -eq 'FAIL' }) +
              @($Run.Results | Where-Object { $_.Status -eq 'WARN' })
    if ($issues.Count -gt 0) {
        [void]$sb.Append('<div class="todo"><h2>Yang perlu ditindaklanjuti</h2><ul>')
        foreach ($r in $issues) {
            [void]$sb.AppendFormat('<li><span class="badge" style="background:{0}">{1}</span> <b>{2}</b>: {3} {4}</li>',
                $script:DiagStatusInfo[$r.Status].Color, $r.Status,
                (ConvertTo-HtmlText $r.Name), (ConvertTo-HtmlText $r.Message), (ConvertTo-HtmlText $r.Advice))
        }
        [void]$sb.Append('</ul></div>')
    }

    # --- Detail semua pengecekan --------------------------------------------
    [void]$sb.Append('<div class="detail"><h2>Detail pengecekan</h2><table class="main"><thead><tr>')
    [void]$sb.Append('<th>Status</th><th>Pengecekan</th><th>Hasil &amp; saran</th></tr></thead><tbody>')
    foreach ($r in $Run.Results) {
        $color = $script:DiagStatusInfo[$r.Status].Color
        [void]$sb.Append('<tr>')
        [void]$sb.AppendFormat('<td><span class="badge" style="background:{0}">{1}</span></td>', $color, $r.Status)
        [void]$sb.AppendFormat('<td><b>{0}</b><br><small>{1} ms</small></td>', (ConvertTo-HtmlText $r.Name), $r.DurationMs)
        [void]$sb.AppendFormat('<td>{0}', (ConvertTo-HtmlText $r.Message))
        if ($r.Advice) {
            [void]$sb.AppendFormat('<div class="advice">Saran: {0}</div>', (ConvertTo-HtmlText $r.Advice))
        }
        [void]$sb.Append((ConvertTo-DiagHtmlData $r.Data))
        [void]$sb.Append('</td></tr>')
    }
    [void]$sb.Append('</tbody></table></div>')

    [void]$sb.AppendFormat('<div class="footer">ITDiag v{0} &middot; dijalankan {1} hak admin</div>',
        (ConvertTo-HtmlText $Run.ToolVersion), $(if ($Run.IsAdmin) { 'dengan' } else { 'tanpa' }))
    [void]$sb.Append('</div></body></html>')
    return $sb.ToString()
}
