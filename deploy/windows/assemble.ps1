# Only for a clean CI checkout. No client files or generated player data belong in this bundle.
param([Parameter(Mandatory)][string]$Stage)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = (New-Item -Type Directory -Path $Stage).FullName
$release = '_build/prod/rel/bezgelor'
& "$PSScriptRoot/check-release.ps1" $release
Copy-Item -Recurse $release "$root/server"

function Get-CheckedZip($Url, $Digest, $Name) {
    $zip = Join-Path $env:RUNNER_TEMP $Name
    curl.exe --proto '=https' -fsSL --retry 3 -o $zip $Url
    if ((Get-FileHash -Algorithm SHA256 $zip).Hash -ne $Digest) {
        throw "Unexpected digest for $Name"
    }
    return $zip
}

$pg = Get-CheckedZip 'https://get.enterprisedb.com/postgresql/postgresql-16.16-4-windows-x64-binaries.zip' `
    '0e826c1a89861d42ebd2cbbb39a98a6ee500e5a4777851b28649351813a9dd96' 'pg16.zip'
7z x $pg "-o$root" 'pgsql/bin/*' 'pgsql/lib/*' 'pgsql/share/*' 'pgsql/doc/*COPYRIGHT*' -y
# Windows OTP 28.5.0.7 embeds OpenSSL 3.5.5 but omits its legacy
# provider. WildStar's original STS protocol requires it. Extract only
# the matching x64 OpenSSL components and their licence, never Git.
$ssl = Get-CheckedZip 'https://github.com/git-for-windows/git/releases/download/v2.53.0.windows.1/MinGit-2.53.0-64-bit.zip' `
    '82b562c918ec87b2ef5316ed79bb199e3a25719bb871a0f10294acf21ebd08cd' 'openssl-source.zip'
7z e $ssl "-o$root/openssl" 'mingw64/lib/ossl-modules/legacy.dll' 'mingw64/bin/libcrypto-3-x64.dll' 'mingw64/share/licenses/openssl/LICENSE' -y
$py = Get-CheckedZip 'https://www.python.org/ftp/python/3.12.10/python-3.12.10-embed-amd64.zip' `
    '4acbed6dd1c744b0376e3b1cf57ce906f9dc9e95e68824584c8099a63025a3c3' 'python.zip'
7z x $py "-o$root/python" -y
foreach ($dir in 'archive','terrain','tbl_extractor','extract') {
    $dest = New-Item -Type Directory -Path "$root/tools/$dir"
    Copy-Item "tools/$dir/*.py" $dest.FullName
}
Copy-Item LICENSE,NOTICE $root
foreach ($file in 'local.py','local.exs','account.py','client.py') {
    Copy-Item "$PSScriptRoot/$file" $root
}
# Keep the clean candidate separate from both test versions.
$env:BEZGELOR_SERVER_VERSION = '1.2.12'
try {
    cargo build --manifest-path tools/bezgelor-local/Cargo.toml --locked --release
    & "$PSScriptRoot/package.ps1" $root "$env:RUNNER_TEMP/bezgelor-local.exe"
} finally {
    Remove-Item Env:BEZGELOR_SERVER_VERSION
}
cargo build --manifest-path tools/bezgelor-local/Cargo.toml --locked --release

# Everything below is exclusive to the test bundle. No player archives on CI.
Get-Content "$PSScriptRoot/fixture.py" | Add-Content "$root/client.py"
$fixture = @'
        {:ok, _} = BezgelorDb.Characters.create_character(account.id, %{
          realm_id: 1, name: "TestHero", sex: 0, race: 1, class: 0,
          faction_id: 166, world_id: 1, world_zone_id: 1
        })
        :created
'@
$source = Get-Content "$root/local.exs" -Raw
Set-Content "$root/local.exs" ($source.Replace("        :created", $fixture))
& "$PSScriptRoot/package.ps1" $root "$env:RUNNER_TEMP/fixture.exe"

# A second signed version exercises the actual upgrade and health probe.
$env:BEZGELOR_SERVER_VERSION = '0.1.1'
try {
    cargo build --manifest-path tools/bezgelor-local/Cargo.toml --locked --release
    & "$PSScriptRoot/package.ps1" $root "$env:RUNNER_TEMP/new-fixture.exe"
} finally {
    Remove-Item Env:BEZGELOR_SERVER_VERSION
}

Copy-Item -Recurse tools/botkit/bezgelor_botkit "$root/tools"
Copy-Item tools/botkit/LICENSE "$root/tools/bezgelor_botkit"
Copy-Item "$PSScriptRoot/login.py" $root
Copy-Item "$PSScriptRoot/probe.exs","$PSScriptRoot/smoke.ps1" $root
Push-Location $root
try {
    7z a -tzip -mx=1 "$env:RUNNER_TEMP/proof.zip" .\*
} finally {
    Pop-Location
}
Get-FileHash "$env:RUNNER_TEMP/proof.zip" | Format-List
