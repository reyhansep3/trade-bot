$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
$env:TRADING_BOT_HOST = '0.0.0.0'
py backend/main.py
