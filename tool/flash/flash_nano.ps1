# Flashing a generated tray table onto the Nasta Nano dispenser
#
# Usage (from a PC with Arduino CLI installed):
#   powershell -ExecutionPolicy Bypass -File flash_nano.ps1 -Port COM7 `
#     -Export calibration.json -Sketch "path\to\nano_dispenser_driver_v5.ino"
#
# The script NEVER edits the original hardware sketch. It writes a generated
# copy into a temporary folder, replaces only the NUM_TRAYS / trayPositions /
# DOOR_X_MM / DOOR_Y_MM constants with the measured calibration, then compiles
# and uploads that copy.

param(
    [Parameter(Mandatory = $true)][string]$Port,
    [Parameter(Mandatory = $true)][string]$Export,
    [Parameter(Mandatory = $true)][string]$Sketch,
    [string]$Fqbn = "arduino:avr:nano"
)

$ErrorActionPreference = "Stop"

if (!(Get-Command arduino-cli -ErrorAction SilentlyContinue)) {
    Write-Host "arduino-cli not found. Install it from https://arduino.github.io/arduino-cli/" -ForegroundColor Red
    exit 1
}

$exportJson = Get-Content -Raw -Path $Export | ConvertFrom-Json
$machineId = $exportJson.machine_id
$points = $exportJson.points

Write-Host "Machine: $machineId"

# Build the tray table: trays 1..15, -1 means not recorded.
$tableLines = @()
$tableLines += "  { 0, 0 },      // 0 (unused)"
for ($tray = 1; $tray -le 15; $tray++) {
    $key = "tray:$tray"
    if ($points.PSObject.Properties.Name -contains $key) {
        $x = [long][math]::Round($points.$key.x)
        $y = [long][math]::Round($points.$key.y)
        $tableLines += "  { $x, $y },   // $tray"
    } else {
        $tableLines += "  { -1, -1 },   // $tray NOT SET"
    }
}
$table = $tableLines -join "`r`n"

$doorX = if ($points.dispense) { [long][math]::Round($points.dispense.x) } else { -1 }
$doorY = if ($points.dispense) { [long][math]::Round($points.dispense.y) } else { -1 }

# Copy the original sketch into a generated build folder (original untouched).
$sketchName = [System.IO.Path]::GetFileNameWithoutExtension($Sketch)
$buildDir = Join-Path $env:TEMP "vendroid_flash\$sketchName"
New-Item -ItemType Directory -Force -Path $buildDir | Out-Null
$generated = Join-Path $buildDir "$sketchName.ino"
Copy-Item -Path $Sketch -Destination $generated -Force
Write-Host "Generated copy: $generated"

$source = Get-Content -Raw -Path $generated

# Replace NUM_TRAYS.
$source = [regex]::Replace(
    $source,
    "const\s+int\s+NUM_TRAYS\s*=\s*\d+\s*;",
    "const int NUM_TRAYS = 15;"
)

# Replace the trayPositions table (spans many lines).
$source = [regex]::Replace(
    $source,
    "const\s+long\s+trayPositions\[[^\]]*\]\[2\]\s*=\s*\{[\s\S]*?\};",
    "const long trayPositions[NUM_TRAYS + 1][2] = {`r`n$table`r`n};"
)

# Replace the door constants.
$source = [regex]::Replace(
    $source,
    "const\s+long\s+DOOR_X_MM\s*=\s*[^;]+;",
    "const long DOOR_X_MM = $doorX;"
)
$source = [regex]::Replace(
    $source,
    "const\s+long\s+DOOR_Y_MM\s*=\s*[^;]+;",
    "const long DOOR_Y_MM = $doorY;"
)

Set-Content -Path $generated -Value $source -Encoding UTF8

if ($source -notmatch "trayPositions\[NUM_TRAYS \+ 1\]\[2\]") {
    Write-Host "WARNING: trayPositions table not replaced - check the sketch format." -ForegroundColor Yellow
}

Write-Host "Compiling for Nano..."
arduino-cli compile --fqbn $Fqbn $buildDir
if ($LASTEXITCODE -ne 0) { Write-Host "Compile failed." -ForegroundColor Red; exit 1 }

Write-Host "Uploading to $Port..."
arduino-cli upload -p $Port --fqbn $Fqbn -i (Get-ChildItem "$buildDir\build" -Recurse -Filter *.hex | Select-Object -First 1).FullName $buildDir
if ($LASTEXITCODE -ne 0) { Write-Host "Upload failed. Check the port and close other serial monitors." -ForegroundColor Red; exit 1 }

Write-Host "Done. Machine $machineId now runs the calibrated table." -ForegroundColor Green
