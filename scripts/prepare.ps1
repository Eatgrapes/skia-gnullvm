$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = Split-Path -Parent $PSScriptRoot
$build = Join-Path $root '.build'
$rustSkia = Join-Path $build 'rust-skia'
$bindings = Join-Path $rustSkia 'skia-bindings'
$source = Join-Path $bindings 'skia'
$commit = ([string]$env:RUST_SKIA_COMMIT).Trim()
$version = ([string]$env:SKIA_VERSION).Trim()
New-Item -ItemType Directory -Force -Path $build | Out-Null

if ($commit) {
    if ($commit -notmatch '^[0-9a-f]{7,40}$') { throw 'Expected a rust-skia commit SHA (7 to 40 hex digits)' }
    if ($commit.Length -lt 40) {
        $commit = gh api "repos/rust-skia/rust-skia/commits/$commit" --jq .sha
    }
} else {
    if (-not $version -or $version -eq 'latest') {
        $version = (Invoke-RestMethod 'https://crates.io/api/v1/crates/skia-safe').crate.max_stable_version
    }
    if ($version -notmatch '^\d+\.\d+\.\d+$') { throw 'Expected latest or a skia-safe version (x.y.z)' }
    $crate = Join-Path $build 'skia-bindings.crate'
    curl.exe -fsSL --retry 3 "https://static.crates.io/crates/skia-bindings/skia-bindings-$version.crate" -o $crate
    $vcs = tar.exe -xOf $crate "skia-bindings-$version/.cargo_vcs_info.json" | ConvertFrom-Json
    $commit = $vcs.git.sha1
}

if ($commit -notmatch '^[0-9a-f]{40}$') { throw 'Could not resolve rust-skia commit' }
git init --quiet $rustSkia
git -C $rustSkia fetch --depth=1 --no-tags https://github.com/rust-skia/rust-skia.git $commit
git -C $rustSkia -c core.autocrlf=false checkout --quiet --detach FETCH_HEAD
$revision = git -C $rustSkia rev-parse HEAD:skia-bindings/skia
$manifest = Join-Path $rustSkia 'skia-safe/Cargo.toml'
$metadata = cargo metadata --manifest-path $manifest --no-deps --format-version 1 | ConvertFrom-Json
$safe = $metadata.packages | Where-Object name -eq 'skia-safe'
if (-not $env:RUST_SKIA_COMMIT -and $safe.version -ne $version) { throw 'Unexpected skia-safe crate version' }
Write-Output "skia-safe $($safe.version), rust-skia $commit, Skia $revision"
"SKIA_VERSION=$($safe.version)" >> $env:GITHUB_ENV
"SKIA_SOURCE=$source" >> $env:GITHUB_ENV
"* skia-safe $($safe.version) ($env:PROFILE_NAME)" >> $env:GITHUB_STEP_SUMMARY
"* [rust-skia $commit](https://github.com/rust-skia/rust-skia/commit/$commit)" >> $env:GITHUB_STEP_SUMMARY
"* [Skia $revision](https://github.com/rust-skia/skia/commit/$revision)" >> $env:GITHUB_STEP_SUMMARY

$archive = Join-Path $build 'skia.tar.gz'
curl.exe -fsSL --retry 3 "https://codeload.github.com/rust-skia/skia/tar.gz/$revision" -o $archive
tar.exe -xzf $archive --strip-components=1 -C $source
git -C $bindings apply --ignore-whitespace "$root/skia-bindings-gnullvm.patch"
$patch = Get-Content -LiteralPath "$root/skia-mingw.patch" -Raw
if (Test-Path -LiteralPath "$source/include/private/base/SkAttributes.h") {
    $patch = $patch.Replace('include/private/SkAttributes.h', 'include/private/base/SkAttributes.h')
}
$exclude = @()
if (-not (Select-String -LiteralPath "$source/src/ports/SkTypeface_win_dw.cpp" -SimpleMatch 'factory3->CreateFontFaceReference(' -Quiet)) {
    $exclude = @('--exclude=*SkTypeface_win_dw.cpp')
}
$patch | git -C $source apply --ignore-whitespace @exclude -
