# Claude Pets one-line installer (Windows):  irm https://raw.githubusercontent.com/durgashankar2409/claude-pets/main/install.ps1 | iex
$ErrorActionPreference = 'Stop'
if (!(Get-Command node -ErrorAction SilentlyContinue)) {
    Write-Host 'Claude Pets needs Node.js. Install it from https://nodejs.org , then run this command again.' -ForegroundColor Yellow
    return
}
$dir = Join-Path $env:USERPROFILE 'claude-pets'
New-Item -ItemType Directory -Force $dir | Out-Null
$base = 'https://raw.githubusercontent.com/durgashankar2409/claude-pets/main'
foreach ($f in 'hook.js', 'pets.ps1', 'install.js') {
    Invoke-WebRequest "$base/$f" -OutFile (Join-Path $dir $f) -UseBasicParsing
}
node (Join-Path $dir 'install.js')
