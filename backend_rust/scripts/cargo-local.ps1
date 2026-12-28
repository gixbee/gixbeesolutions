param([Parameter(ValueFromRemainingArguments = $true)][string[]]$CargoArguments)
$ErrorActionPreference = 'Stop'
$backend = Split-Path -Parent $PSScriptRoot
$isolatedCargo = Join-Path $env:USERPROFILE '.codex\toolchains\gixbee-cargo'
if (Test-Path -LiteralPath (Join-Path $isolatedCargo 'bin\cargo.exe')) {
  $env:CARGO_HOME = $isolatedCargo
  if (-not $env:RUSTUP_HOME) {
    $localRustup = Join-Path $backend 'target\rustup'
    $env:RUSTUP_HOME = if (Test-Path -LiteralPath (Join-Path $localRustup 'settings.toml')) {
      $localRustup
    } else {
      Join-Path $env:USERPROFILE '.codex\toolchains\gixbee-rustup'
    }
  }
  $env:PATH = (Join-Path $isolatedCargo 'bin') + ';' + $env:PATH
}
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$devkitBin = Join-Path $env:USERPROFILE '.codex\toolchains\w64devkit\bin'
$cargoToolchain = @()
if (Test-Path -LiteralPath (Join-Path $devkitBin 'gcc.exe')) {
  $env:PATH = $devkitBin + ';' + $env:PATH
  # The explicit GNU host overrides rustup's automatic toolchain file lookup.
  $toolchain = Get-Content -LiteralPath (Join-Path $backend 'rust-toolchain.toml') -Raw
  if ($toolchain -notmatch '(?m)^\s*channel\s*=\s*"(\d+\.\d+\.\d+)"\s*$') {
    throw 'Expected a pinned Rust version in rust-toolchain.toml.'
  }
  $cargoToolchain = @("+$($Matches[1])-x86_64-pc-windows-gnu")
} elseif (Test-Path -LiteralPath $vswhere) {
  $vsRoot = & $vswhere -latest -products '*' -property installationPath
  if ($vsRoot) {
    $vcvars = Join-Path $vsRoot 'VC\Auxiliary\Build\vcvars64.bat'
    if (Test-Path -LiteralPath $vcvars) {
      $environmentScript = Join-Path ([IO.Path]::GetTempPath()) ('gixbee-vcvars-' + [guid]::NewGuid() + '.cmd')
      try {
        [IO.File]::WriteAllLines($environmentScript, @('@call "' + $vcvars + '" >nul', '@if errorlevel 1 exit /b 1', '@set'))
        $compilerEnvironment = & cmd.exe /d /c $environmentScript
        if ($LASTEXITCODE -ne 0) { throw 'Visual Studio compiler environment could not be initialized.' }
      } finally { Remove-Item -LiteralPath $environmentScript -ErrorAction SilentlyContinue }
      foreach ($entry in $compilerEnvironment) {
        if ($entry -match '^(PATH|LIB|LIBPATH|INCLUDE|VCINSTALLDIR|VCToolsInstallDir|WindowsSdkDir|WindowsSDKVersion|UniversalCRTSdkDir|UCRTVersion)=(.*)$') {
          [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2], 'Process')
        }
      }
    }
  }
}
Push-Location $backend
try {
  & cargo @cargoToolchain @CargoArguments
  exit $LASTEXITCODE
} finally { Pop-Location }
