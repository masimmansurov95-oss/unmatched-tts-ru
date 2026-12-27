# Докачивает в кэш Tabletop Simulator недостающие файлы мода Unmatched RU.
# Рабочие файлы не трогает. Битые заменяет только после удачной загрузки, старый файл уходит в папку backup.
param([string]$Mods = '', [string]$Links = (Join-Path $PSScriptRoot 'links.txt'))
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
Add-Type -AssemblyName System.Net.Http
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
[Net.ServicePointManager]::DefaultConnectionLimit = 12

if (Get-Process -Name 'Tabletop Simulator' -ErrorAction SilentlyContinue) {
  Write-Host 'Сначала закройте Tabletop Simulator и запустите ещё раз.' -ForegroundColor Yellow; exit 1
}
if (-not $Mods) { $Mods = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'My Games\Tabletop Simulator\Mods' }
while (-not (Test-Path -LiteralPath $Mods -PathType Container)) {
  Write-Host "Не нашёл папку: $Mods" -ForegroundColor Yellow
  $Mods = (Read-Host 'Вставьте полный путь к папке Mods').Trim().Trim('"')
  if (-not $Mods) { exit 1 }
}
Write-Host "Кэш: $Mods"

function Get-Ext([byte[]]$b, [string]$kind) {
  if ($b.Length -lt 16) { return $null }
  $s = [Text.Encoding]::ASCII.GetString($b, 0, [Math]::Min(4096, $b.Length))
  if ($kind -eq 'Images') {
    if ($b[0] -eq 0x89 -and $s.Substring(1,3) -ceq 'PNG') { return '.png' }
    if ($b[0] -eq 0xFF -and $b[1] -eq 0xD8) { return '.jpg' }
    if ($s.Substring(0,4) -ceq 'RIFF' -and $s.Substring(8,4) -ceq 'WEBP') { return '.webp' }
    if ($s.Substring(4,4) -ceq 'ftyp') { return '.mp4' }
    if ($b[0] -eq 0x1A -and $b[1] -eq 0x45) { return '.webm' }
  } elseif ($kind -eq 'Assetbundles') {
    if ($s.Substring(0,5) -ceq 'Unity') { return '.unity3d' }
  } elseif ($kind -eq 'Audio') {
    if ($s.Substring(0,3) -ceq 'ID3' -or ($b[0] -eq 0xFF -and $b[1] -ge 0xE0)) { return '.mp3' }
    if ($s.Substring(0,4) -ceq 'OggS') { return '.ogg' }
    if ($s.Substring(0,4) -ceq 'RIFF') { return '.wav' }
  } elseif ($kind -eq 'Models') {
    if ($s -notmatch '^\W*<' -and $s -match '(?m)^\s*(v|#|o|g|mtllib)\s') { return '.obj' }
  }
  return $null
}
function Test-Broken($file, [string]$kind) {
  if ($file.Length -lt 16) { return $true }
  $fs = [IO.File]::Open($file.FullName, 'Open', 'Read', 'ReadWrite')
  try {
    $n = [int][Math]::Min(4096, $file.Length)
    $h = New-Object byte[] $n; [void]$fs.Read($h, 0, $n)
    $e = Get-Ext $h $kind
    if (-not $e) { return $true }
    if ($e -eq '.png') {   # у недокачанного PNG нет завершающего блока IEND
      [void]$fs.Seek(-$n, 'End')
      $t = New-Object byte[] $n; [void]$fs.Read($t, 0, $n)
      return -not [Text.Encoding]::ASCII.GetString($t).Contains('IEND')
    }
    return $false
  } finally { $fs.Dispose() }
}

$index = @{}
foreach ($k in 'Images','Models','Assetbundles','Audio') {
  $dir = Join-Path $Mods $k
  [void][IO.Directory]::CreateDirectory($dir)
  foreach ($f in Get-ChildItem -LiteralPath $dir -File) { if ($f.Extension -ne '.part') { $index["$k|$($f.BaseName)"] = $f } }
}
$todo = New-Object Collections.ArrayList; $total = 0; $ok = 0; $bad = 0
foreach ($line in [IO.File]::ReadAllLines($Links, [Text.Encoding]::UTF8)) {
  if (-not $line) { continue }
  $p = $line.Split("`t"); $total++
  $stem = $p[1] -replace '[^A-Za-z0-9]', ''
  $old = $index["$($p[0])|$stem"]
  if (-not $old) { $old = $index["$($p[0])|" + $stem.Replace('httpssteamusercontentaakamaihdnet', 'httpcloud3steamusercontentcom')] }
  if ($old -and -not (Test-Broken $old $p[0])) { $ok++; continue }
  if ($old) { $bad++ }
  [void]$todo.Add([pscustomobject]@{ Kind=$p[0]; Url=$p[1]; Where=$p[2]; Stem=$stem; Old=$old; Err=''; Ok=$false })
}
Write-Host "Всего в моде: $total | уже есть: $ok | битых: $bad | качаем: $($todo.Count)"

$client = New-Object Net.Http.HttpClient
$client.Timeout = [TimeSpan]::FromMinutes(5)
[void]$client.DefaultRequestHeaders.TryAddWithoutValidation('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)')
$backup = Join-Path $PSScriptRoot 'backup'
$done = 0; $bytes = 0L
$queue = @($todo)
for ($try = 1; $try -le 4 -and $queue.Count; $try++) {
  if ($try -gt 1) { Write-Host "`nПовтор $($try - 1): осталось $($queue.Count)"; Start-Sleep -Seconds (5 * $try) }
  $next = New-Object Collections.ArrayList
  for ($i = 0; $i -lt $queue.Count; $i += 6) {
    $batch = @($queue[$i..([Math]::Min($i + 5, $queue.Count - 1))])
    $tasks = @($batch | ForEach-Object { $client.GetAsync($_.Url) })
    for ($j = 0; $j -lt $batch.Count; $j++) {
      $it = $batch[$j]; $r = $null; $retry = $true
      try {
        $r = $tasks[$j].GetAwaiter().GetResult()
        $code = [int]$r.StatusCode
        if ($code -ne 200) { $retry = $code -notin 404, 410; throw "HTTP $code" }
        if ("$($r.RequestMessage.RequestUri)" -match 'imgur\.com/removed') { $retry = $false; throw 'картинка удалена с imgur' }
        $data = $r.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
        $ext = Get-Ext $data $it.Kind
        if (-not $ext) { throw 'сервер отдал не тот тип файла' }
        $dest = Join-Path (Join-Path $Mods $it.Kind) ($it.Stem + $ext)
        [IO.File]::WriteAllBytes("$dest.part", $data)
        if ($it.Old) {
          [void][IO.Directory]::CreateDirectory($backup)
          Move-Item -LiteralPath $it.Old.FullName -Destination $backup -Force
          $rawDir = Join-Path $Mods "$($it.Kind) Raw"
          if (Test-Path -LiteralPath $rawDir) {
            Get-ChildItem -LiteralPath $rawDir -File -Filter "$($it.Old.BaseName).*" | Move-Item -Destination $backup -Force
          }
          $it.Old = $null
        }
        Move-Item -LiteralPath "$dest.part" -Destination $dest -Force
        $it.Ok = $true; $done++; $bytes += $data.Length
      } catch {
        $x = $_.Exception; while ($x.InnerException) { $x = $x.InnerException }
        $it.Err = $x.Message
        if ($retry) { [void]$next.Add($it) }
      } finally { if ($r) { $r.Dispose() } }
    }
    Write-Host ("`rСкачано {0} из {1}, {2:N0} МБ   " -f $done, $todo.Count, ($bytes / 1MB)) -NoNewline
  }
  $queue = @($next)
}
Write-Host ''
$fail = @($todo | Where-Object { -not $_.Ok })
$report = Join-Path $PSScriptRoot 'report.txt'
$out = @("Скачано: $done. Не удалось: $($fail.Count).") + @($fail | ForEach-Object { "$($_.Err)`t$($_.Kind)`t$($_.Where)`t$($_.Url)" })
[IO.File]::WriteAllLines($report, [string[]]$out, (New-Object Text.UTF8Encoding $true))
Write-Host "Готово. Скачано: $done, не удалось: $($fail.Count)" -ForegroundColor Green
if ($fail.Count) { Write-Host "Список проблемных файлов: $report" }
