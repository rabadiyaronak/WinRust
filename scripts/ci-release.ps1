# CI release step (.github/workflows/release.yml): writes manifest.txt and manifest.sig for the built installer, signed
# with the key in $env:WINRUST_SIGNING_KEY_HEX (64 hex characters, the format of tools/winrust-sign), then checks the
# signature against the public key built into the exe (WINRUST_UPDATE_KEY in .cargo\config.toml). A secret that does not
# match fails the release before anything is published.
#   scripts\ci-release.ps1 -ForkRev 1 -Out dist        (after build-all.ps1 and `cargo build --release -p winrust-sign`)
param([Parameter(Mandatory)][string]$ForkRev, [Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
if ($ForkRev -notmatch '^\d{1,9}$') { throw 'ForkRev must be 1-9 digits' }

# v<package version>.<fork rev>: the same string the exe reports (src/update `current()` with WINRUST_FORK_REV)
$toml = Get-Content "$root\Cargo.toml" -Raw
if ($toml -notmatch '(?m)^version = "(\d+\.\d+\.\d+)"') { throw 'no version in Cargo.toml' }
$version = "v$($Matches[1]).$ForkRev"

$cfg = Get-Content "$root\.cargo\config.toml" -Raw
if ($cfg -notmatch '(?m)^WINRUST_UPDATE_KEY = "([0-9a-f]{64})"') { throw 'WINRUST_UPDATE_KEY (64 hex) is missing in .cargo\config.toml' }
$pub = $Matches[1]
if (-not $env:WINRUST_SIGNING_KEY_HEX) { throw 'WINRUST_SIGNING_KEY_HEX is empty: is the secret set in the release environment?' }

$sign = "$root\target\release\winrust-sign.exe"
New-Item -ItemType Directory -Force $Out | Out-Null
$exe = Join-Path $Out 'WinRust.exe'
Copy-Item "$root\target\release\plugin-launcher.exe" $exe -Force
$sha = (Get-FileHash $exe -Algorithm SHA256).Hash.ToLower()
$manifest = Join-Path $Out 'manifest.txt'
$sig = Join-Path $Out 'manifest.sig'
$utf8 = New-Object Text.UTF8Encoding $false
[IO.File]::WriteAllText($manifest, "winrust-manifest 1`nversion $version`n$sha WinRust.exe`n", $utf8)

# the private key exists on disk only for the one sign call
$tmp = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { $env:TEMP }
$key = Join-Path $tmp ("winrust-signing-" + [guid]::NewGuid() + ".key")
try {
    [IO.File]::WriteAllText($key, $env:WINRUST_SIGNING_KEY_HEX.Trim(), $utf8)
    $env:WINRUST_SIGNING_KEY = $key
    & $sign sign $manifest $sig
    if ($LASTEXITCODE) { throw 'signing failed (is the secret 64 hex characters?)' }
}
finally {
    Remove-Item $key -Force -ErrorAction SilentlyContinue
    Remove-Item Env:WINRUST_SIGNING_KEY -ErrorAction SilentlyContinue
}

& $sign verify $manifest $sig $pub
if ($LASTEXITCODE) { throw 'the signing secret does not match WINRUST_UPDATE_KEY: release refused' }

"$version  $sha  WinRust.exe"
if ($env:GITHUB_OUTPUT) { "version=$version" | Out-File -Append -Encoding utf8 $env:GITHUB_OUTPUT }
