# Wird von .github/workflows/import.yml aufgerufen, wenn auf der Seite "Importieren" o. Ä. gedrückt wurde.
# Titel "Neue Tour" + ein Calimoto-Link pro Zeile (optional "Name | Link")  |  "Stopp <TourId> …" + ein Link/Ort pro Zeile (optional "Name | Link")  |  "Löschen <TourId>"
# "Umbenennen <TourId> …" + neuer Name  |  "Gruppieren …" + JSON {"gruppen":[{"name":"…","touren":["<TourId>"]}]}
# "Anordnen <TourId> …" + JSON-Plan (Reihenfolge der Zwischenstopps, von der Seite erzeugt)
# Schreibt das Ergebnis nach $env:RUNNER_TEMP/result.md und bei Erfolg die Datei ok.
$ErrorActionPreference = 'Stop'
$title = "$env:ISSUE_TITLE"; $body = "$env:ISSUE_BODY"
$outDir = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }
$tool = Join-Path $PSScriptRoot 'touren.ps1'
$log = New-Object System.Collections.Generic.List[string]; $ok = $true

function Invoke-Step([string]$label, [scriptblock]$sb) {
  try { $r = & $sb | Select-Object -Last 1; $log.Add("✅ $r") }
  catch { $script:ok = $false; $log.Add("❌ ${label}: $($_.Exception.Message)") } }

if ($title -match '^\s*Stopp\s+([A-Za-z0-9_-]+)') {
  $id = $Matches[1]; $n = 0
  foreach ($line in ($body -split "`r?`n")) {
    $l = $line.Trim(); if (-not $l -or $l.StartsWith('>') -or $l.StartsWith('<!--') -or $l.StartsWith('#')) { continue }
    $name = $null
    if (-not $l.StartsWith('http') -and $l -match '^(.+?)\s*\|\s*(.+)$') { $name = $Matches[1].Trim(); $l = $Matches[2].Trim() }
    $n++
    if ($name) { Invoke-Step $l { & $tool -Stopp $l -TourId $id -Name $name } } else { Invoke-Step $l { & $tool -Stopp $l -TourId $id } }
  }
  if ($n -eq 0) { $ok = $false; $log.Add('❌ Kein Link oder Ort gefunden.') }
}
elseif ($title -match '^\s*Anordnen\s+([A-Za-z0-9_-]+)') {
  $id = $Matches[1]; $a = $body.IndexOf('{'); $b = $body.LastIndexOf('}')
  if ($a -lt 0 -or $b -le $a) { $ok = $false; $log.Add('❌ Kein Plan gefunden.') }
  else { $json = $body.Substring($a, $b - $a + 1); Invoke-Step $id { & $tool -Anordnen $id -Plan $json } }
}
elseif ($title -match '^\s*Gruppieren\b') {
  $a = $body.IndexOf('{'); $b = $body.LastIndexOf('}')
  if ($a -lt 0 -or $b -le $a) { $ok = $false; $log.Add('❌ Kein Plan gefunden.') }
  else { $json = $body.Substring($a, $b - $a + 1); Invoke-Step 'Gruppen' { & $tool -Gruppieren -Plan $json } }
}
elseif ($title -match '^\s*Umbenennen\s+([A-Za-z0-9_-]+)') {
  $id = $Matches[1]; $name = "$($body -split "`r?`n" | ForEach-Object Trim | Where-Object { $_ } | Select-Object -First 1)"
  Invoke-Step $id { & $tool -Umbenennen $id -Name $name }
}
elseif ($title -match '^\s*L(ö|oe)schen\s+([A-Za-z0-9_-]+)') {
  $id = $Matches[2]; Invoke-Step $id { & $tool -Loeschen $id }
}
else {
  $gesehen = New-Object System.Collections.Generic.List[string]
  foreach ($line in ("$title`n$body" -split "`r?`n")) {
    foreach ($m in [regex]::Matches($line, 'https?://(?:www\.)?calimoto\.com/[^\s<>")]+')) {
      $u = $m.Value; if ($gesehen.Contains($u)) { continue }; $gesehen.Add($u)
      $name = if ($line.Substring(0, $m.Index) -match '^\s*([^|]*[^|\s])\s*\|\s*$') { $Matches[1] } else { '' }
      Invoke-Step $u { & $tool -Tour $u -Name $name }
    }
  }
  if (-not $gesehen.Count) { $ok = $false; $log.Add('❌ Kein Calimoto-Link gefunden. Er muss so aussehen: https://calimoto.com/de/calimotour/…-tt-XXXX') }
}

$text = ($log -join "`n") + "`n`n" + $(if ($ok) { 'Fertig. In ca. einer Minute auf der Seite sichtbar.' } else { 'Nicht alles hat geklappt. Bitte Link prüfen und neu senden.' })
[IO.File]::WriteAllText((Join-Path $outDir 'result.md'), $text)
if ($ok) { [IO.File]::WriteAllText((Join-Path $outDir 'ok'), '1') }
$text
