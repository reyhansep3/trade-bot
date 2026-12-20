$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
$backend = Start-Process -FilePath 'py' -ArgumentList @('backend/main.py') -PassThru -NoNewWindow
try {
  flutter run -d windows
} finally {
  Stop-Process -Id $backend.Id -ErrorAction SilentlyContinue
}
