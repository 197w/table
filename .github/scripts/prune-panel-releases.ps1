# Zostawia w Supabase (panel-releases/windows) tylko najnowsze instalatory panelu, domyślnie dwa.
# TablePanelSetup.exe (link do pierwszej instalacji) i latest.json zostają zawsze, wersja z latest.json też.
# Ten sam skrypt sprząta TableDev (FOLDER=tabledev, SETUP=TableDevSetup).
# Kasuje przez Storage API kluczem serwisowym: baza nie pozwala usuwać plików zapytaniem SQL.
#
# Zmienne: SUPABASE_URL, SERVICE_KEY, KEEP (ile wersji zostawić, domyślnie 2), DRY_RUN ('true': tylko lista),
# FOLDER (folder w panel-releases, domyślnie windows), SETUP (początek nazwy instalatora, domyślnie TablePanelSetup).

$ErrorActionPreference = 'Stop'
if (-not $env:SUPABASE_URL -or -not $env:SERVICE_KEY) {
  throw 'Brakuje SUPABASE_URL albo SUPABASE_SERVICE_ROLE_KEY w sekretach repozytorium.'
}
$keep = if ($env:KEEP) { [int]$env:KEEP } else { 2 }
if ($keep -lt 1) { throw "Trzeba zostawić co najmniej jedną wersję, a KEEP = $keep." }
$dryRun = $env:DRY_RUN -eq 'true'
$folder = if ($env:FOLDER) { $env:FOLDER } else { 'windows' }
$setup = if ($env:SETUP) { $env:SETUP } else { 'TablePanelSetup' }
if ($folder -notmatch '^[a-z0-9-]+$' -or $setup -notmatch '^[A-Za-z0-9]+$') { throw "Zła nazwa folderu albo instalatora: $folder, $setup." }
$base = "$($env:SUPABASE_URL.TrimEnd('/'))/storage/v1"
$headers = @{ Authorization = "Bearer $env:SERVICE_KEY"; apikey = $env:SERVICE_KEY }

$latest = Invoke-RestMethod -Uri "$base/object/public/panel-releases/$folder/latest.json" -Headers @{ 'Cache-Control' = 'no-cache' }
if (-not $latest.version) { throw 'latest.json nie ma numeru wersji, nic nie kasuję.' }

$files = @()
$offset = 0
do {
  $body = @{ prefix = $folder; limit = 1000; offset = $offset; sortBy = @{ column = 'name'; order = 'asc' } } | ConvertTo-Json
  # Odpowiedź to tablica JSON; ForEach-Object rozkłada ją na pojedyncze pliki.
  $page = @(Invoke-RestMethod -Method Post -Uri "$base/object/list/panel-releases" -Headers $headers -ContentType 'application/json' -Body $body | ForEach-Object { $_ })
  $files += $page
  $offset += $page.Count
} while ($page.Count -eq 1000)

$installers = foreach ($f in $files) {
  if ([string]$f.name -match "^$setup-(\d+)\.(\d+)\.(\d+)\.exe$") {
    [pscustomobject]@{
      Name = $f.name
      Version = [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])"
      Size = [long]$f.metadata.size
    }
  }
}
$sorted = @($installers | Sort-Object Version -Descending)
$kept = @($sorted | Select-Object -First $keep)
$remove = @($sorted | Select-Object -Skip $keep | Where-Object { $_.Version -ne [version]$latest.version })

if (-not ($kept.Version -contains [version]$latest.version)) {
  throw "Wersja z latest.json ($($latest.version)) nie jest wśród $keep najnowszych instalatorów, nic nie kasuję."
}

Write-Output "Wszystkich instalatorów: $($sorted.Count). Zostają: $(($kept | ForEach-Object { $_.Version }) -join ', ') (latest.json: $($latest.version))."
$megabytes = [math]::Round((($remove | Measure-Object Size -Sum).Sum) / 1MB, 1)
Write-Output "Do usunięcia: $($remove.Count) ($megabytes MB): $(($remove | Sort-Object Version | ForEach-Object { $_.Version }) -join ', ')"
if ($remove.Count -eq 0) { Write-Output 'Nie ma nic do usunięcia.'; return }
if ($dryRun) { Write-Output 'Próba: nic nie zostało usunięte.'; return }

for ($i = 0; $i -lt $remove.Count; $i += 50) {
  $batch = @($remove[$i..([math]::Min($i + 49, $remove.Count - 1))] | ForEach-Object { "$folder/$($_.Name)" })
  $body = @{ prefixes = $batch } | ConvertTo-Json
  $deleted = @(Invoke-RestMethod -Method Delete -Uri "$base/object/panel-releases" -Headers $headers -ContentType 'application/json' -Body $body | ForEach-Object { $_ })
  if ($deleted.Count -ne $batch.Count) { throw "Usunięto $($deleted.Count) z $($batch.Count) plików w tej partii." }
}
Write-Output "Usunięto $($remove.Count) instalatorów ($megabytes MB)."
