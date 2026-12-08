# Builds dist\Justaboard.exe, a single file: the engine (host\) with the desktop app (desktop\)
# and the UsbDk installer embedded. Run on Windows with flutter and go.
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$root = Get-Location

# UsbDk (Apache 2.0, https://github.com/daynix/UsbDk), installed by the setup wizard.
$usbdkVersion = '1.0.22'
$usbdkUrl = "https://github.com/daynix/UsbDk/releases/download/v1.00-22/UsbDk_$($usbdkVersion)_x64.msi"

Push-Location desktop
flutter build windows --release --no-tree-shake-icons
Pop-Location
$bundle = 'desktop\build\windows\x64\runner\Release'

$msi = Join-Path $bundle 'UsbDk.msi'
if (-not (Test-Path $msi)) { Invoke-WebRequest $usbdkUrl -OutFile $msi }

$zip = 'host\app.zip'
if (Test-Path $zip) { Remove-Item $zip }
Compress-Archive -Path "$bundle\*" -DestinationPath $zip

New-Item -ItemType Directory -Force dist | Out-Null
Push-Location host
$env:CGO_ENABLED = '0'
go build -tags bundle -trimpath -ldflags '-H windowsgui -s -w' -o "$root\dist\Justaboard.exe" .
Pop-Location
Remove-Item $zip
Write-Output 'dist\Justaboard.exe'
