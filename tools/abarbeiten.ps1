# Arbeitet alle offenen Anfragen (GitHub-Issues) des Besitzers ab: Tour importieren, Stopp einbauen, Tour löschen.
# Wird von .github/workflows/import.yml aufgerufen (bei neuer Anfrage und zusätzlich alle paar Minuten).
# Anfragen mit Kommentar gelten als bereits bearbeitet (z. B. Fehler) und werden übersprungen.
$ErrorActionPreference = 'Stop'
$owner = $env:OWNER
$list = @(gh issue list --state open --author $owner --limit 20 --json number,title,body,comments | ConvertFrom-Json | ForEach-Object { $_ })
$todo = @($list | Where-Object { @($_.comments).Count -eq 0 })
if (-not $todo) { 'Nichts zu tun.'; return }

git config user.name 'github-actions[bot]'
git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
$pushed = $false
foreach ($i in ($todo | Sort-Object number)) {
  "== #$($i.number) $($i.title)"
  $dir = Join-Path ([IO.Path]::GetTempPath()) "anfrage-$($i.number)"
  New-Item -ItemType Directory -Force $dir | Out-Null
  $env:RUNNER_TEMP = $dir; $env:ISSUE_TITLE = $i.title; $env:ISSUE_BODY = "$($i.body)"
  & (Join-Path $PSScriptRoot 'aus-issue.ps1') | Out-Host
  git add tours.json
  git diff --cached --quiet
  if ($LASTEXITCODE -ne 0) {
    git commit -q -m "Import: $($i.title)"
    git pull --rebase -q; git push -q
    $pushed = $true
  }
  # erst schließen, dann kommentieren: "offen mit Kommentar" bedeutet für die Seite einen Fehler
  if (Test-Path (Join-Path $dir 'ok')) { gh issue close $i.number | Out-Null }
  gh issue comment $i.number --body-file (Join-Path $dir 'result.md') | Out-Null
}
if ($pushed -and $env:GITHUB_REPOSITORY) { gh api -X POST "repos/$env:GITHUB_REPOSITORY/pages/builds" | Out-Null }
