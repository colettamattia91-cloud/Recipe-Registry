# Ritaglia gli screenshot fatti da /rrshots (local-tests\dev\Shots.lua).
#
#   .\RecipeRegistry_Forever\local-tests\dev\crop-shots.ps1
#   .\RecipeRegistry_Forever\local-tests\dev\crop-shots.ps1 -Pad 20
#
# Il comando scrive in RecipeRegistryLogDB.shots dove stava ogni finestra, in
# frazioni dello schermo, e l'ora dello scatto. Questo legge quelle righe dalle
# SavedVariables (arrivano sul disco al /reload), trova lo screenshot di ogni
# scena per l'ora del file, e ne ritaglia l'unione delle finestre con un
# margine. I ritagli vanno in build\shots\ come <personaggio>-<scena>.png: se una
# scena e' stata scattata piu' volte, resta l'ultima.
#
# Le frazioni valgono a qualunque risoluzione: si moltiplicano per la misura
# dell'immagine, non dello schermo di chi lancia lo script.
param(
    [string]$ClientPath = "C:\Program Files (x86)\World of Warcraft\_forever_",
    [int]$Pad = 12,
    [int]$Slack = 3,
    [string]$Lua = "C:\Program Files (x86)\Lua\5.1\lua.exe",
    [string]$OutDir
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

$addonRoot = Resolve-Path (Join-Path $PSScriptRoot "..\..")
if (-not $OutDir) { $OutDir = Join-Path $addonRoot "..\build\shots" }

# Solo il file dell'account (Account\<nome>\SavedVariables): sotto i reami ci
# sono quelli per personaggio, con lo stesso nome e scritti nello stesso istante,
# ma il registro degli scatti non sta li'.
$sv = Get-ChildItem -Path (Join-Path $ClientPath "WTF\Account") -Recurse -File -Filter "RecipeRegistry_Forever.lua" -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match '\\Account\\[^\\]+\\SavedVariables\\[^\\]+$' } |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $sv) { throw "SavedVariables di RecipeRegistry_Forever non trovate sotto $ClientPath\WTF\Account" }

# Le righe del registro, una per scatto: l'unione dei rettangoli la fa Lua,
# che legge il file come lo legge WoW.
$reader = @'
dofile(arg[1])
local log = RecipeRegistryLogDB and RecipeRegistryLogDB.shots or {}
for i, e in ipairs(log) do
  local x0, y0, x1, y1
  for _, r in pairs(e.rects or {}) do
    x0 = math.min(x0 or r.x0, r.x0)
    y0 = math.min(y0 or r.y0, r.y0)
    x1 = math.max(x1 or r.x1, r.x1)
    y1 = math.max(y1 or r.y1, r.y1)
  end
  if x0 and e.at then
    print(string.format("%d|%s|%s|%d|%.4f|%.4f|%.4f|%.4f", i, e.scene, e.char or "", e.at, x0, y0, x1, y1))
  end
end
'@
$readerPath = Join-Path ([IO.Path]::GetTempPath()) "rr-crop-shots-$PID.lua"
[IO.File]::WriteAllText($readerPath, $reader)
try {
    $lines = & $Lua $readerPath $sv.FullName
    if ($LASTEXITCODE -ne 0) { throw "Lua non ha letto $($sv.FullName)" }
} finally {
    Remove-Item -LiteralPath $readerPath -Force -ErrorAction SilentlyContinue
}
if (-not $lines) {
    Write-Host "Nessuno scatto nel registro: /rrshots in gioco, poi /reload"
    return
}

$shotsDir = Join-Path $ClientPath "Screenshots"
$pictures = @(Get-ChildItem -LiteralPath $shotsDir -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -match '^\.(png|jpe?g)$' })
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$invariant = [Globalization.CultureInfo]::InvariantCulture
$done = 0

foreach ($line in @($lines)) {
    $p = $line.Split('|')
    $scene, $char = $p[1], $p[2]
    $when = [DateTimeOffset]::FromUnixTimeSeconds([long]$p[3]).LocalDateTime
    $match = $pictures |
        Where-Object { [Math]::Abs(($_.LastWriteTime - $when).TotalSeconds) -le $Slack } |
        Sort-Object { [Math]::Abs(($_.LastWriteTime - $when).TotalSeconds) } |
        Select-Object -First 1
    if (-not $match) {
        Write-Warning "$scene ($char, $($when.ToString('dd/MM HH:mm:ss'))): nessuno screenshot a quell'ora in $shotsDir"
        continue
    }
    $f = @(4, 5, 6, 7 | ForEach-Object { [double]::Parse($p[$_], $invariant) })
    $image = [System.Drawing.Image]::FromFile($match.FullName)
    try {
        $x0 = [Math]::Max(0, [int][Math]::Floor($f[0] * $image.Width) - $Pad)
        $y0 = [Math]::Max(0, [int][Math]::Floor($f[1] * $image.Height) - $Pad)
        $x1 = [Math]::Min($image.Width, [int][Math]::Ceiling($f[2] * $image.Width) + $Pad)
        $y1 = [Math]::Min($image.Height, [int][Math]::Ceiling($f[3] * $image.Height) + $Pad)
        if ($x1 -le $x0 -or $y1 -le $y0) {
            Write-Warning "$($scene): rettangolo vuoto ($line)"
            continue
        }
        $source = New-Object System.Drawing.Rectangle($x0, $y0, ($x1 - $x0), ($y1 - $y0))
        $bitmap = New-Object System.Drawing.Bitmap($source.Width, $source.Height)
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        try {
            $graphics.DrawImage($image, (New-Object System.Drawing.Rectangle(0, 0, $source.Width, $source.Height)),
                $source, [System.Drawing.GraphicsUnit]::Pixel)
        } finally {
            $graphics.Dispose()
        }
        $safeChar = ($char -replace '[^\p{L}\p{Nd}]', '')
        $name = if ($safeChar) { "$safeChar-$scene.png" } else { "$scene.png" }
        $out = Join-Path $OutDir $name
        $bitmap.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
        $bitmap.Dispose()
        Write-Host ("{0,-10} {1,4}x{2,-4} da {3} -> {4}" -f $scene, $source.Width, $source.Height, $match.Name, $name)
        $done++
    } finally {
        $image.Dispose()
    }
}
Write-Host "$done ritagli in $(Resolve-Path $OutDir)"
