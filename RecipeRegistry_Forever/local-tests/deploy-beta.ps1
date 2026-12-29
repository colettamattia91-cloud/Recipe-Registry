# Installa l'albero Forever nel client beta, per provarlo in gioco.
#
# Non e' packaging: il packager vero e' release.sh con il .pkgmeta. Questo copia
# e basta, saltando quello che non deve girare su un client (local-tests).
#
#   .\RecipeRegistry_Forever\local-tests\deploy-beta.ps1           installa
#   .\RecipeRegistry_Forever\local-tests\deploy-beta.ps1 -Fresh    installa e azzera
#   .\RecipeRegistry_Forever\local-tests\deploy-beta.ps1 -Release  installa sul canale release
#   .\RecipeRegistry_Forever\local-tests\deploy-beta.ps1 -Zip      e ne fa uno zip in build\
#   .\RecipeRegistry_Forever\local-tests\deploy-beta.ps1 -Shots    con /rrshots, per gli screenshot
#
# -Release serve a provare una build con chi ha l'addon pubblicato. La build dev
# parla sul prefisso RRDEV e chi ha la release non la sente: per una prova con la
# gilda si cambia il canale nel TOC installato, non in quello del repo, che resta
# dev. Va bene finche' la build non tocca il sync: e' su quel prefisso che parla
# tutta la gilda.
#
# La versione diventa quella dell'ultimo tag forever-v, con -test in coda. Non
# una data: l'avviso "A newer Recipe Registry is out" confronta le versioni
# leggendone solo le cifre, e chi la vede se la salva. test-20261227 sarebbe la
# versione 20261227, piu' nuova di ogni release che verra': tutta la gilda
# avrebbe l'avviso, e per sempre. 0.2.10-test vale 0.2.10, quindi nessuno lo
# vede. Per la stessa ragione niente cifre dopo -test; la data va nel Build-ID,
# che si mostra soltanto.
#
# -Zip impacchetta la cartella installata, TOC compreso, per darla a un compagno:
# con -Release lo zip e' sul canale release anche lui.
#
# -Shots aggiunge local-tests\dev\Shots.lua, il comando /rrshots che prepara le
# scene degli screenshot e le scatta (spiegato nel file). Va in Dev\ e in coda
# al TOC installato, mai in quello del repo; il deploy dopo, senza -Shots, lo
# toglie con le altre cose che non sono nel repo. Con -Zip no: lo zip va a un
# compagno, e un comando di prova non e' per lui.
#
# Azzerare le SavedVariables era il default, perche' partire puliti e' l'unico
# modo di distinguere "l'addon ha letto questo dal client" da "l'addon si ricorda
# una lettura di mezz'ora fa". Non lo e' piu': da quando quel file contiene anche
# i dump delle professioni, azzerarlo per sbaglio costa un giro in gioco per
# mestiere. Adesso si azzera solo chiedendolo, con -Fresh.
#
# ATTENZIONE al momento in cui si lancia -Fresh. WoW tiene le SavedVariables in
# memoria mentre giochi e le riscrive al /reload e al logout: azzerare i file
# mentre sei in gioco non serve a niente, perche' il prossimo /reload ci riscrive
# sopra quello che l'addon ha in pancia. Va fatto con il client **alla schermata
# di selezione personaggio**, o chiuso. Lo script lo ricorda quando lo fa.
param(
    [string]$ClientPath = "C:\Program Files (x86)\World of Warcraft\_classic_beta_",
    [switch]$Fresh,
    [switch]$Collector,
    [switch]$Release,
    [switch]$Zip,
    [switch]$Shots
)

$ErrorActionPreference = "Stop"

if ($Shots -and $Zip) {
    throw "-Shots con -Zip no: lo zip e' per un compagno, /rrshots e' solo per noi"
}

$addonRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$addonName = "RecipeRegistry_Forever"
$addonsDir = Join-Path $ClientPath "Interface\AddOns"
$target    = Join-Path $addonsDir $addonName

if (-not (Test-Path $addonsDir)) {
    throw "Cartella AddOns non trovata: $addonsDir"
}

# le cartelle che il TOC carica, piu' i file di contorno. local-tests resta fuori:
# e' l'attrezzatura, non l'addon
$folders = @("Core", "Data", "Integrations", "Libs", "Orders", "Sync", "UI")
$files   = @("$addonName.toc", "Bindings.xml", "LICENSE")

New-Item -ItemType Directory -Force -Path $target | Out-Null
foreach ($f in $folders) {
    $src = Join-Path $addonRoot $f
    if (Test-Path $src) { Copy-Item -Path $src -Destination $target -Recurse -Force }
}
foreach ($f in $files) {
    $src = Join-Path $addonRoot $f
    if (Test-Path $src) { Copy-Item -Path $src -Destination $target -Force }
}

# Togliere cio' che non c'e' piu' nel repo. Copy-Item sovrascrive ma non
# cancella, quindi senza questo una libreria rimossa dal sorgente resta nel
# client per sempre: inerte finche' nessun TOC la nomina, e una sorpresa il
# giorno che qualcuno la nomina di nuovo.
$expected = @{}
foreach ($f in $folders + $files) { $expected[$f] = $true }
foreach ($existing in Get-ChildItem $target) {
    if (-not $expected.ContainsKey($existing.Name)) {
        $resolved = [IO.Path]::GetFullPath($existing.FullName)
        $targetPrefix = [IO.Path]::GetFullPath($target).TrimEnd('\') + '\'
        if (-not $resolved.StartsWith($targetPrefix, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Cleanup path outside addon: $resolved"
        }
        try {
            Remove-Item $existing.FullName -Recurse -Force -ErrorAction Stop
            Write-Host "Rimosso   $($existing.Name) (non e' piu' nel repo)"
        } catch {
            Write-Warning "Non ho potuto rimuovere $($existing.Name): $($_.Exception.Message)"
        }
    }
}
# e dentro le cartelle, file per file. Fino al 26/12 si guardavano solo le
# librerie, per cartella: un file tolto o rinominato in UI, Orders o Core
# restava nel client, inerte finche' il TOC non lo nomina, ma contato fra i
# file installati e trovato da chi cercava nella cartella del client.
foreach ($f in $folders) {
    $srcDir = Join-Path $addonRoot $f
    $dstDir = Join-Path $target $f
    if (-not ((Test-Path $srcDir) -and (Test-Path $dstDir))) { continue }
    $srcRoot = [IO.Path]::GetFullPath($srcDir).TrimEnd('\') + '\'
    $dstRoot = [IO.Path]::GetFullPath($dstDir).TrimEnd('\') + '\'
    foreach ($item in Get-ChildItem -LiteralPath $dstDir -Recurse -File -Force) {
        $full = [IO.Path]::GetFullPath($item.FullName)
        if (-not $full.StartsWith($dstRoot, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Cleanup path outside $($f): $full"
        }
        $relative = $full.Substring($dstRoot.Length)
        if (-not (Test-Path -LiteralPath (Join-Path $srcRoot $relative))) {
            try {
                Remove-Item -LiteralPath $full -Force -ErrorAction Stop
                Write-Host "Rimosso   $f\$relative (non e' piu' nel repo)"
            } catch {
                Write-Warning "Non ho potuto rimuovere $f\$($relative): $($_.Exception.Message)"
            }
        }
    }
    # le cartelle rimaste vuote, dalla piu' profonda: una libreria tolta sparisce intera
    $dirs = Get-ChildItem -LiteralPath $dstDir -Recurse -Directory -Force | Sort-Object { $_.FullName.Length } -Descending
    foreach ($dir in $dirs) {
        if (-not (Get-ChildItem -LiteralPath $dir.FullName -Force)) {
            $relative = [IO.Path]::GetFullPath($dir.FullName).Substring($dstRoot.Length)
            Remove-Item -LiteralPath $dir.FullName -Force
            Write-Host "Rimossa   $f\$relative (vuota)"
        }
    }
}

if ($Release) {
    $tocPath = Join-Path $target "$addonName.toc"
    $toc = [IO.File]::ReadAllText($tocPath)
    $stampDay = Get-Date -Format "yyyyMMdd"
    $lastTag = git -C $addonRoot tag --list 'forever-v*' --sort=-v:refname 2>$null | Select-Object -First 1
    if (-not ($lastTag -match '^forever-v(\d+\.\d+\.\d+)$')) {
        throw "Nessun tag forever-vX.Y.Z da cui prendere la versione (trovato: '$lastTag')"
    }
    $version = "$($Matches[1])-test"
    # [^\r\n]* e non .*: il TOC ha fine riga CRLF, e .* si mangerebbe il \r
    $toc = $toc -replace '(?m)^## X-Build-Channel:[^\r\n]*', '## X-Build-Channel: release'
    $toc = $toc -replace '(?m)^## X-Build-ID:[^\r\n]*', "## X-Build-ID: forever-test-$stampDay"
    $toc = $toc -replace '(?m)^## Version:[^\r\n]*', "## Version: $version"
    if ($toc -notmatch '(?m)^## X-Build-Channel: release' -or $toc -notmatch "(?m)^## Version: $([regex]::Escape($version))") {
        throw "Canale o versione non cambiati nel TOC installato: $tocPath"
    }
    [IO.File]::WriteAllText($tocPath, $toc, (New-Object Text.UTF8Encoding($false)))
    Write-Host "Canale release (prefisso RecipeRegistry), versione $version"
}

if ($Shots) {
    $devDir = Join-Path $target "Dev"
    New-Item -ItemType Directory -Force -Path $devDir | Out-Null
    Copy-Item -LiteralPath (Join-Path $addonRoot "local-tests\dev\Shots.lua") -Destination $devDir -Force
    $tocPath = Join-Path $target "$addonName.toc"
    $toc = [IO.File]::ReadAllText($tocPath)
    $newline = if ($toc.Contains("`r`n")) { "`r`n" } else { "`n" }
    $toc = $toc.TrimEnd("`r", "`n") + $newline + "Dev\Shots.lua" + $newline
    [IO.File]::WriteAllText($tocPath, $toc, (New-Object Text.UTF8Encoding($false)))
    Write-Host "Comando /rrshots installato: dopo il deploy serve riavviare WoW, il TOC e' cambiato"
}

$count = (Get-ChildItem $target -Recurse -File | Measure-Object).Count
Write-Host "Copiati $count file in $target"

if ($Zip) {
    $buildDir = Join-Path $addonRoot "..\build"
    New-Item -ItemType Directory -Force -Path $buildDir | Out-Null
    $channel = if ($Release) { "release" } else { "dev" }
    $zipPath = Join-Path (Resolve-Path $buildDir) "$addonName-$channel-$(Get-Date -Format 'yyyyMMdd-HHmm').zip"
    # -Path della cartella, non del suo contenuto: nello zip deve esserci
    # RecipeRegistry_Forever\, la cartella che va in AddOns
    Compress-Archive -Path $target -DestinationPath $zipPath -Force
    Write-Host "Zip: $zipPath"
}

if ($Collector) {
    $collectorName = 'RecipeRegistry_Forever_Collector'
    $collectorTarget = Join-Path $addonsDir $collectorName
    New-Item -ItemType Directory -Force -Path $collectorTarget | Out-Null
    foreach ($file in @('Collector.lua', "$collectorName.toc")) {
        Copy-Item -LiteralPath (Join-Path $addonRoot "Tools\$collectorName\$file") -Destination $collectorTarget -Force
    }
    Write-Host 'Collector installato: /rrdump cattura il mestiere aperto, /rrdump status elenca i dump.'
}

if (-not $Fresh) {
    Write-Host "SavedVariables lasciate com'erano (usa -Fresh per azzerarle)"
    return
}

# Svuotare invece di cancellare: il file resta, WoW lo rilegge vuoto e l'addon
# riparte con i suoi default. Cancellarlo darebbe lo stesso risultato ma tocca
# meno bene una cartella di sistema.
$saved = Get-ChildItem -Path (Join-Path $ClientPath "WTF") -Recurse -File -Filter "$addonName.lua" -ErrorAction SilentlyContinue
if (-not $saved) {
    Write-Host "Nessuna SavedVariable da azzerare (mai avviato su questo client?)"
} else {
    # I dump delle professioni non sono dati di prova, sono l'ingresso del
    # generatore del dataset: costano un giro in gioco per mestiere e non si
    # rifanno con un tasto. Prima di azzerare, il file si mette da parte.
    $backupDir = Join-Path $addonRoot "Tools\dumps"
    foreach ($s in $saved) {
        $where = $s.FullName.Substring($ClientPath.Length + 1)
        $content = Get-Content -Path $s.FullName -Raw -ErrorAction SilentlyContinue
        if ($content -and $content.Contains('["dumps"]')) {
            if (-not (Test-Path $backupDir)) { New-Item -ItemType Directory -Force -Path $backupDir | Out-Null }
            $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
            $backup = Join-Path $backupDir "$stamp-$addonName.lua"
            Set-Content -Path $backup -Value $content -NoNewline
            Write-Host "Salvati i dump in Tools\dumps\$stamp-$addonName.lua"
        }
        Set-Content -Path $s.FullName -Value "" -NoNewline
        Write-Host "Azzerata  $where"
    }
}

Write-Host ""
Write-Host "Ricorda: perche' l'azzeramento valga, il client deve essere alla schermata"
Write-Host "di selezione personaggio o chiuso. Se sei in gioco, il prossimo /reload"
Write-Host "riscrive i dati che l'addon ha ancora in memoria."
