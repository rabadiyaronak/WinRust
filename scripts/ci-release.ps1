# CI release signing (.github/workflows/release.yml, job `publish`): writes manifest.txt and manifest.sig for a built
# installer, the format src/update reads. It runs no Rust code at all: the build happened in another job, without the
# secret. The key ($env:WINRUST_SIGNING_KEY_HEX: the 64-hex seed tools/winrust-sign writes) is used only by OpenSSL.
# Refuses, before anything is published, when:
#   - the public key built into the exe (WINRUST_UPDATE_KEY in .cargo\config.toml) is not in its bytes,
#   - the secret's public key is not that key,
#   - the signature does not verify.
#   scripts\ci-release.ps1 -ForkRev 1 -Exe path\to\plugin-launcher.exe -Out dist
param(
    [Parameter(Mandatory)][string]$ForkRev,
    [Parameter(Mandatory)][string]$Exe,
    [Parameter(Mandatory)][string]$Out,
    [string]$OpenSsl = "$env:ProgramFiles\Git\usr\bin\openssl.exe"
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
# \A..\z: '$' would also accept a trailing newline. No leading zero: "01" and "1" would be two tags of one version.
if ($ForkRev -notmatch '\A[1-9][0-9]{0,8}\z') { throw "ForkRev must be 1-9 digits without a leading zero, got '$ForkRev'" }
if (-not (Test-Path $OpenSsl)) { throw "OpenSSL not found at $OpenSsl" }

# v<package version>.<fork rev>: the string the exe reports (src/update `current()` with WINRUST_FORK_REV)
$toml = Get-Content "$root\Cargo.toml" -Raw
if ($toml -notmatch '(?m)^version = "(\d+\.\d+\.\d+)"') { throw 'no version in Cargo.toml' }
$version = "v$($Matches[1]).$ForkRev"

$cfg = Get-Content "$root\.cargo\config.toml" -Raw
if ($cfg -notmatch '(?m)^WINRUST_UPDATE_KEY = "([0-9a-f]{64})"') { throw 'WINRUST_UPDATE_KEY (64 lower-case hex) is missing in .cargo\config.toml' }
$pub = $Matches[1]
$exeBytes = [IO.File]::ReadAllBytes($Exe)
if ([Text.Encoding]::ASCII.GetString($exeBytes).IndexOf($pub, [StringComparison]::Ordinal) -lt 0) {
    throw "the installer does not carry the public key ${pub}: it was not built with this .cargo\config.toml"
}
$seed = "$env:WINRUST_SIGNING_KEY_HEX".Trim()
if ($seed -notmatch '\A[0-9a-fA-F]{64}\z') { throw 'WINRUST_SIGNING_KEY_HEX must be 64 hex characters: is the secret set in the release environment?' }

function ConvertFrom-Hex([string]$h) {
    $b = New-Object byte[] ($h.Length / 2)
    for ($i = 0; $i -lt $b.Length; $i++) { $b[$i] = [Convert]::ToByte($h.Substring($i * 2, 2), 16) }
    , $b
}
function Invoke-OpenSsl([string[]]$a) {
    & $OpenSsl @a
    if ($LASTEXITCODE) { throw "openssl $($a[0]) failed" }
}

New-Item -ItemType Directory -Force $Out | Out-Null
$asset = Join-Path $Out 'WinRust.exe'
[IO.File]::WriteAllBytes($asset, $exeBytes)
$sha = (Get-FileHash $asset -Algorithm SHA256).Hash.ToLower()
$manifest = Join-Path $Out 'manifest.txt'
$sigHex = Join-Path $Out 'manifest.sig'
$utf8 = New-Object Text.UTF8Encoding $false
[IO.File]::WriteAllText($manifest, "winrust-manifest 1`nversion $version`n$sha WinRust.exe`n", $utf8)

$tmp = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { $env:TEMP }
$id = [guid]::NewGuid()
$key = Join-Path $tmp "winrust-$id.key.der"
$sigBin = Join-Path $tmp "winrust-$id.sig"
$pubDer = Join-Path $tmp "winrust-$id.pub.der"
try {
    # PKCS#8 for a raw ed25519 seed (RFC 8410): fixed 16-byte prefix + the 32-byte seed. On disk only for these calls.
    [IO.File]::WriteAllBytes($key, (ConvertFrom-Hex ('302e020100300506032b657004220420' + $seed)))
    Invoke-OpenSsl @('pkey', '-inform', 'DER', '-in', $key, '-pubout', '-outform', 'DER', '-out', $pubDer)
    $derivedPub = -join ([IO.File]::ReadAllBytes($pubDer) | Select-Object -Last 32 | ForEach-Object { $_.ToString('x2') })
    if ($derivedPub -ne $pub) { throw "the signing secret belongs to public key $derivedPub, not $pub (WINRUST_UPDATE_KEY): release refused" }
    Invoke-OpenSsl @('pkeyutl', '-sign', '-rawin', '-keyform', 'DER', '-inkey', $key, '-in', $manifest, '-out', $sigBin)
    Remove-Item $key -Force # the private key is not needed past this point

    # Check the signature with the public key alone (SubjectPublicKeyInfo prefix + the 32 bytes of WINRUST_UPDATE_KEY)
    [IO.File]::WriteAllBytes($pubDer, (ConvertFrom-Hex ('302a300506032b6570032100' + $pub)))
    Invoke-OpenSsl @('pkeyutl', '-verify', '-rawin', '-pubin', '-keyform', 'DER', '-inkey', $pubDer, '-in', $manifest, '-sigfile', $sigBin)
    $sig = -join ([IO.File]::ReadAllBytes($sigBin) | ForEach-Object { $_.ToString('x2') })
    if ($sig.Length -ne 128) { throw 'unexpected signature length' }
    [IO.File]::WriteAllText($sigHex, "$sig`n", $utf8)
}
finally {
    Remove-Item $key, $sigBin, $pubDer -Force -ErrorAction SilentlyContinue
}

"$version  $sha  WinRust.exe"
if ($env:GITHUB_OUTPUT) { [IO.File]::AppendAllText($env:GITHUB_OUTPUT, "version=$version`n", $utf8) } # no BOM
