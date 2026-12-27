# Unmatched RU: устанавливает восстановленные компоненты в кэш Tabletop Simulator,
# кладёт мод в Saves и докачивает недостающие файлы из Steam.
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
if (Get-Process -Name 'Tabletop Simulator' -ErrorAction SilentlyContinue) {
  Write-Host 'Сначала закройте Tabletop Simulator и запустите ещё раз.' -ForegroundColor Yellow; exit 1
}
$Mods = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'My Games\Tabletop Simulator\Mods'
while (-not (Test-Path -LiteralPath $Mods -PathType Container)) {
  Write-Host "Не нашёл папку: $Mods" -ForegroundColor Yellow
  $Mods = (Read-Host 'Вставьте полный путь к папке Mods').Trim().Trim('"')
  if (-not $Mods) { exit 1 }
}
$src = Join-Path $PSScriptRoot 'files\Mods'
$n = 0
foreach ($f in Get-ChildItem -LiteralPath $src -Recurse -File) {
  $rel = $f.FullName.Substring($src.Length).TrimStart('\')
  $dst = Join-Path $Mods $rel
  [void][IO.Directory]::CreateDirectory((Split-Path $dst))
  Copy-Item -LiteralPath $f.FullName -Destination $dst -Force
  # старая обработанная копия, если была, мешает: TTS пересоздаст её сам
  $raw = Join-Path (Join-Path $Mods ((Split-Path $rel) + ' Raw')) ([IO.Path]::GetFileNameWithoutExtension($rel))
  Get-ChildItem -Path "$raw.*" -ErrorAction SilentlyContinue | Remove-Item -Force
  $n++
}
$saves = Join-Path (Split-Path $Mods) 'Saves'
[void][IO.Directory]::CreateDirectory($saves)
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'files\TS_Save_901.json') -Destination $saves -Force
Write-Host "Установлено восстановленных файлов: $n. Мод сохранён в: $saves" -ForegroundColor Green
Write-Host 'Теперь проверяю, все ли остальные файлы мода скачаны...'
& (Join-Path $PSScriptRoot 'download.ps1') -Mods $Mods
