# Uploads the local release keystore to GitHub Actions secrets, once.
# Run it yourself from the repo root:   .\scripts\setup-signing.ps1
# It reads android\key.properties (git-ignored) so no password is typed or
# copied by hand, and sends each value to `gh secret set` through stdin.
$ErrorActionPreference = 'Stop'
$repo = 'jake750/sada-voice'
$propsFile = Join-Path $PSScriptRoot '..\android\key.properties'
if (-not (Test-Path $propsFile)) { throw "android\key.properties not found. It holds the local keystore path and passwords." }

$p = @{}
Get-Content $propsFile | ForEach-Object { if ($_ -match '^\s*(\w+)\s*=\s*(.*)$') { $p[$matches[1]] = $matches[2].Trim() } }
$ks = $p.storeFile
if (-not (Test-Path $ks)) { throw "Keystore $ks not found." }

function Set-Secret([string]$name, [string]$value) {
  $tmp = New-TemporaryFile
  try {
    [IO.File]::WriteAllText($tmp, $value)
    # stdin straight from the file: exact bytes, nothing on the command line
    cmd /c "gh secret set $name -R $repo < `"$tmp`""
    if ($LASTEXITCODE -ne 0) { throw "gh secret set $name failed" }
  } finally { Remove-Item $tmp -Force }
}

Set-Secret 'ANDROID_KEYSTORE_BASE64' ([Convert]::ToBase64String([IO.File]::ReadAllBytes($ks)))
Set-Secret 'ANDROID_KEYSTORE_PASSWORD' $p.storePassword
Set-Secret 'ANDROID_KEY_PASSWORD' $p.keyPassword
if ($p.keyAlias -and $p.keyAlias -ne 'release') { gh variable set ANDROID_KEY_ALIAS -R $repo --body $p.keyAlias }
gh secret list -R $repo
Write-Host "Done. Keep a backup of ${ks}: every future APK must be signed with it." -ForegroundColor Green
