# Pflege von tours.json für die Motorradtouren-Seite.
#   .\tools\touren.ps1 -Tour  'https://calimoto.com/de/calimotour/...-tt-XXXX' [-Name 'Alpenrunde']  # Calimoto-Tour importieren/aktualisieren (mit -Name auch umbenennen)
#   .\tools\touren.ps1 -Stopp 'https://maps.app.goo.gl/...' -TourId XXXX [-Name 'Tanken']  # Zwischenstopp hinzufügen (zuerst "nicht zugeordnet")
#   .\tools\touren.ps1 -Anordnen XXXX -Plan '{"stopps":[{"key":"…","nach":3}],"offen":["…"],"weg":["…"]}'  # Stopps einordnen
#   .\tools\touren.ps1 -Umbenennen XXXX -Name 'Alpenrunde'                         # Tour umbenennen
#   .\tools\touren.ps1 -Gruppieren -Plan '{"gruppen":[{"name":"Berlin","touren":["XXXX"]},{"name":"","touren":["YYYY"]}]}'  # Gruppen und Reihenfolge
#   .\tools\touren.ps1 -Loeschen XXXX                                              # Tour entfernen
#   .\tools\touren.ps1 -Liste
param([string]$Tour, [string]$Stopp, [string]$TourId, [string]$Name, [string]$Loeschen, [string]$Umbenennen, [string]$Anordnen, [string]$Plan, [switch]$Gruppieren, [switch]$Liste)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$file = Join-Path $root 'tours.json'
$enc = New-Object Text.UTF8Encoding $false
$tours = @()
if (Test-Path $file) { $tours = @(([IO.File]::ReadAllText($file, [Text.Encoding]::UTF8) | ConvertFrom-Json) | ForEach-Object { $_ }) }
function Save-Tours($list) {
  $json = ConvertTo-Json -InputObject @($list) -Depth 8 -Compress
  [IO.File]::WriteAllText($file, $json, $enc) }
function Get-Dist($a1, $o1, $a2, $o2) {
  $r = [math]::PI / 180; $dA = ($a2 - $a1) * $r; $dO = ($o2 - $o1) * $r
  $h = [math]::Sin($dA / 2) * [math]::Sin($dA / 2) + [math]::Cos($a1 * $r) * [math]::Cos($a2 * $r) * [math]::Sin($dO / 2) * [math]::Sin($dO / 2)
  return 12742000 * [math]::Asin([math]::Sqrt($h)) }

# Kennung eines Stopps: eigene sid, bei älteren Stopps die Koordinaten (so rechnet auch die Seite)
function Get-CoordKey($s) {
  $inv = [Globalization.CultureInfo]::InvariantCulture
  return ([double]$s.lat).ToString('0.#####', $inv) + ',' + ([double]$s.lon).ToString('0.#####', $inv) }
function New-Sid { return 's' + [guid]::NewGuid().ToString('N').Substring(0, 7) }
function Get-Offen($t) { if ($t.PSObject.Properties['offen']) { return @($t.offen | Where-Object { $_ }) } else { return @() } }

# Setzt Zwischenstopps an ihre Plätze. "nach" = Anzahl der Streckenpunkte davor.
# Was der Plan nicht nennt (z. B. gerade erst hinzugefügt), bleibt, wo es ist.
function Set-Anordnung($t, $plan) {
  $route = @($t.stops | Where-Object { -not $_.extra })
  $pool = New-Object System.Collections.ArrayList
  $n = 0
  foreach ($s in @($t.stops)) { if ($s.extra) { [void]$pool.Add(@{ s = $s; nach = $n }) } else { $n++ } }
  foreach ($s in (Get-Offen $t)) { [void]$pool.Add(@{ s = $s; nach = $null }) }
  $take = { param($key) foreach ($p in @($pool)) { if ($p.s.sid -eq $key -or (Get-CoordKey $p.s) -eq $key) { $pool.Remove($p); return $p } } }
  $buckets = @{}; for ($i = 0; $i -le $route.Count; $i++) { $buckets[$i] = New-Object System.Collections.ArrayList }
  $offen = New-Object System.Collections.ArrayList
  foreach ($k in @($plan.weg | Where-Object { $_ })) { [void](& $take $k) }
  foreach ($e in @($plan.stopps | Where-Object { $_ })) {
    $p = & $take $e.key
    if ($p) { [void]$buckets[[math]::Max(0, [math]::Min($route.Count, [int]$e.nach))].Add($p.s) } }
  foreach ($k in @($plan.offen | Where-Object { $_ })) { $p = & $take $k; if ($p) { [void]$offen.Add($p.s) } }
  foreach ($p in $pool) { if ($null -eq $p.nach) { [void]$offen.Add($p.s) } else { [void]$buckets[[math]::Min($route.Count, $p.nach)].Add($p.s) } }

  $list = New-Object System.Collections.ArrayList; $prev = $null
  for ($i = 0; $i -le $route.Count; $i++) {
    if ($i -gt 0) { [void]$list.Add($route[$i - 1]); $prev = $route[$i - 1] }
    foreach ($s in $buckets[$i]) {
      $km = if ($prev) { [math]::Round([double]$prev.km + (Get-Dist $prev.lat $prev.lon $s.lat $s.lon) / 1000, 1) } else { 0 }
      $sid = if ($s.sid) { $s.sid } else { New-Sid }
      $neu = [pscustomobject][ordered]@{ name = $s.name; lat = $s.lat; lon = $s.lon; km = $km; exact = $true; extra = $true; sid = $sid }
      [void]$list.Add($neu); $prev = $neu } }
  $t.stops = @($list)
  $rest = @($offen | ForEach-Object { [pscustomobject][ordered]@{ name = $_.name; lat = $_.lat; lon = $_.lon; exact = $true; extra = $true; sid = $(if ($_.sid) { $_.sid } else { New-Sid }) } })
  $t | Add-Member -NotePropertyName offen -NotePropertyValue $rest -Force }

# Führt die Strecke durch die Zwischenstopps: Straßenroute "Punkt davor -> Stopp(s) -> Punkt danach",
# genau wie Google Maps die Etappe fährt. Ergebnis in $t.umwege, die Seite ersetzt damit das alte Stück.
# Gibt zurück, wie viele Stücke nicht berechnet werden konnten.
function Set-Umwege($t) {
  try { [Net.ServicePointManager]::SecurityProtocol = 'SystemDefault' } catch {}
  $inv = [Globalization.CultureInfo]::InvariantCulture
  $alt = @{}; if ($t.PSObject.Properties['umwege']) { foreach ($u in @($t.umwege | Where-Object { $_ })) { $alt[$u.key] = $u } }
  $list = @($t.stops); $neu = New-Object System.Collections.ArrayList; $fehlt = 0; $i = 0
  while ($i -lt $list.Count) {
    if (-not $list[$i].extra) { $i++; continue }
    $von = [math]::Max(0, $i - 1); while ($i -lt $list.Count -and $list[$i].extra) { $i++ }
    $teil = @($list[$von..([math]::Min($i, $list.Count - 1))])
    $key = @($teil | ForEach-Object { Get-CoordKey $_ }) -join ';'
    if ($alt[$key]) { [void]$neu.Add($alt[$key]); continue }
    $weg = @($teil | ForEach-Object { ([double]$_.lon).ToString('0.#####', $inv) + ',' + ([double]$_.lat).ToString('0.#####', $inv) }) -join ';'
    $r = $null
    foreach ($dienst in 'https://router.project-osrm.org', 'https://routing.openstreetmap.de/routed-car') {
      try { $r = Invoke-RestMethod "$dienst/route/v1/driving/${weg}?overview=full&geometries=polyline" -TimeoutSec 20 -UserAgent 'route-import/1.0'
        if ($r.code -eq 'Ok') { break } else { $r = $null } } catch { $r = $null } }
    if (-not $r) { $fehlt++; continue }
    [void]$neu.Add([pscustomobject][ordered]@{ key = $key; km = [math]::Round($r.routes[0].distance / 1000, 1); min = [int][math]::Round($r.routes[0].duration / 60); track = $r.routes[0].geometry }) }
  $t | Add-Member -NotePropertyName umwege -NotePropertyValue @($neu) -Force
  return $fehlt }

if ($Liste) { $tours | ForEach-Object { "{0} | {1} | {2} km | {3} Wegpunkte" -f $_.id, $_.name, $_.km, @($_.stops).Count }; return }

if ($Tour) {
  $tmp = Join-Path ([IO.Path]::GetTempPath()) 'tournav'
  $out = & (Join-Path $PSScriptRoot 'import-calimoto.ps1') -Url $Tour -OutDir $tmp
  $id = ([regex]'^OK (\S+)').Match(($out | Select-Object -Last 1)).Groups[1].Value
  if (-not $id) { throw "Import fehlgeschlagen: $out" }
  $t = [IO.File]::ReadAllText((Join-Path $tmp "$id.json"), [Text.Encoding]::UTF8).Trim([char]0xFEFF) | ConvertFrom-Json
  $t.PSObject.Properties.Remove('originalPunkte'); $t.PSObject.Properties.Remove('trackPunkte')
  $old = $tours | Where-Object { $_.id -eq $id }
  if ($old) { # Namen und Zwischenstopps behalten; hat sich die Strecke geändert, müssen die Stopps neu zugeordnet werden
    $t.name = $old.name
    $extra = @($old.stops | Where-Object { $_.extra }); $offen = @(Get-Offen $old)
    if (@($old.stops | Where-Object { -not $_.extra }).Count -eq @($t.stops).Count) {
      $neu = $t.stops; $i = 0
      $t.stops = @(foreach ($s in $old.stops) { if ($s.extra) { $s } else { $neu[$i]; $i++ } })
    } else { $offen = @($extra) + @($offen) }
    if ($offen.Count) { $t | Add-Member -NotePropertyName offen -NotePropertyValue @($offen) -Force } }
  if ($Name) { $t.name = $Name } # eigener Name geht vor
  if ($old -and $old.PSObject.Properties['umwege']) { $t | Add-Member -NotePropertyName umwege -NotePropertyValue @($old.umwege) -Force }
  [void](Set-Umwege $t)
  if ($old -and $old.gruppe) { $t | Add-Member -NotePropertyName gruppe -NotePropertyValue $old.gruppe -Force }
  # neue Touren kommen nach oben, vorhandene behalten ihren Platz
  $tours = @(if ($old) { foreach ($x in $tours) { if ($x.id -eq $id) { $t } else { $x } } } else { $t; $tours })
  Save-Tours $tours
  "TOUR $id | $($t.name) | $($t.km) km"
  return
}

if ($Stopp) {
  $t = $tours | Where-Object { $_.id -eq $TourId }
  if (-not $t) { throw "Tour '$TourId' nicht gefunden. Vorhanden: $(($tours | ForEach-Object id) -join ', ')" }
  $res = & (Join-Path $PSScriptRoot 'resolve-stop.ps1') -Eingabe $Stopp | Select-Object -Last 1 | ConvertFrom-Json
  if ($res.error) { throw "Stopp nicht gefunden: $($res.error)" }
  $nm = if ($Name) { $Name } elseif ($res.name) { $res.name } else { 'Zwischenstopp' }
  $new = [pscustomobject][ordered]@{ name = $nm; lat = $res.lat; lon = $res.lon; exact = $true; extra = $true; sid = (New-Sid) }
  $t | Add-Member -NotePropertyName offen -NotePropertyValue @(@(Get-Offen $t) + $new) -Force
  Save-Tours $tours
  "STOPP '$nm' ($($res.lat), $($res.lon)) zu '$($t.name)' hinzugefügt, noch keiner Etappe zugeordnet"
  return
}

if ($Anordnen) {
  $t = $tours | Where-Object { $_.id -eq $Anordnen }
  if (-not $t) { throw "Tour '$Anordnen' nicht gefunden." }
  Set-Anordnung $t ($Plan | ConvertFrom-Json)
  $fehlt = Set-Umwege $t
  Save-Tours $tours
  "ANGEORDNET '$($t.name)': $(@($t.stops | Where-Object { $_.extra }).Count) Zwischenstopp(s) in Etappen, $(@(Get-Offen $t).Count) nicht zugeordnet$(if ($fehlt) { ". Achtung: $fehlt Umweg(e) konnten nicht berechnet werden, dort ist die Linie gerade" })"
  return
}
# Reihenfolge und Gruppen setzen. Was der Plan nicht nennt (z. B. gerade erst importiert), behält seine Gruppe und kommt ans Ende.
if ($Gruppieren) {
  $rest = New-Object System.Collections.ArrayList; foreach ($x in $tours) { [void]$rest.Add($x) }
  $neu = New-Object System.Collections.ArrayList; $namen = New-Object System.Collections.ArrayList
  foreach ($g in @(($Plan | ConvertFrom-Json).gruppen | Where-Object { $_ })) {
    $gn = ("$($g.name)" -replace '\s+', ' ').Trim()
    foreach ($gid in @($g.touren | Where-Object { $_ })) {
      $x = $rest | Where-Object { $_.id -ceq $gid } | Select-Object -First 1
      if (-not $x) { continue }
      $rest.Remove($x); [void]$neu.Add($x)
      if ($gn) { $x | Add-Member -NotePropertyName gruppe -NotePropertyValue $gn -Force; if (-not $namen.Contains($gn)) { [void]$namen.Add($gn) } }
      else { $x.PSObject.Properties.Remove('gruppe') } } }
  if (-not $neu.Count) { throw 'Der Plan enthält keine bekannte Tour.' }
  Save-Tours (@($neu) + @($rest))
  "GRUPPIERT: $(if ($namen.Count) { $namen -join ', ' } else { 'keine Gruppen, nur Reihenfolge' })"
  return
}
if ($Umbenennen) {
  $t = $tours | Where-Object { $_.id -eq $Umbenennen }
  if (-not $t) { throw "Tour '$Umbenennen' nicht gefunden." }
  if (-not "$Name".Trim()) { throw 'Kein neuer Name angegeben.' }
  $alt = $t.name; $t.name = $Name.Trim(); Save-Tours $tours
  "UMBENANNT '$alt' in '$($t.name)'"; return
}
if ($Loeschen) {
  $n = @($tours).Count; $tours = @($tours | Where-Object { $_.id -ne $Loeschen })
  if (@($tours).Count -eq $n) { throw "Tour '$Loeschen' nicht gefunden." }
  Save-Tours $tours; "GELÖSCHT $Loeschen"; return
}
Get-Help $PSCommandPath
