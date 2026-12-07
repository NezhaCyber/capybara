# install.ps1 -- install a released capybara binary on Windows (x64 / arm64).
#
#   irm https://raw.githubusercontent.com/NezhaCyber/capybara/main/packaging/install.ps1 | iex
#
# Downloads the release zip, verifies its SHA-256 checksum against SHA256SUMS,
# installs capybara.exe and capybara-mcp.exe into %LOCALAPPDATA%\capybara\bin,
# and adds that directory to the current user's PATH.

$ErrorActionPreference = "Stop"

$Repo    = if ($env:CAPYBARA_REPO)    { $env:CAPYBARA_REPO }    else { "NezhaCyber/capybara" }
$Version = if ($env:CAPYBARA_VERSION) { $env:CAPYBARA_VERSION } else { "" }
$Prefix  = if ($env:CAPYBARA_PREFIX)  { $env:CAPYBARA_PREFIX }  else { Join-Path $env:LOCALAPPDATA "capybara" }

$Arch = switch ($env:PROCESSOR_ARCHITECTURE) {
    "AMD64" { "amd64" }
    "ARM64" { "arm64" }
    default { throw "Unsupported Windows architecture: $env:PROCESSOR_ARCHITECTURE" }
}

if (-not $Version) {
    $api = "https://api.github.com/repos/$Repo/releases/latest"
    $rel = Invoke-RestMethod -Uri $api -Headers @{ "User-Agent" = "capybara-installer" }
    $Version = ($rel.tag_name -replace '^v', '')
    if (-not $Version) { throw "Could not determine latest release version from $api" }
}

$Name = "capybara-$Version-windows-$Arch"
$ZipName = "$Name.zip"
$Base = if ($env:CAPYBARA_BASE) { $env:CAPYBARA_BASE } else { "https://github.com/$Repo/releases/download/v$Version" }

Write-Host "capybara $Version for windows/$Arch"

$Tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("capybara-install-" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $Tmp -Force | Out-Null

try {
    $ZipPath = Join-Path $Tmp $ZipName
    $SumPath = Join-Path $Tmp "SHA256SUMS"

    Write-Host "  downloading $Base/$ZipName"
    Invoke-WebRequest -Uri "$Base/$ZipName" -OutFile $ZipPath
    Invoke-WebRequest -Uri "$Base/SHA256SUMS" -OutFile $SumPath

    $Expected = $null
    foreach ($line in Get-Content $SumPath) {
        if ($line -match "^\s*([0-9a-fA-F]{64})\s+$([regex]::Escape($ZipName))\s*$") {
            $Expected = $Matches[1].ToLowerInvariant()
            break
        }
    }
    if (-not $Expected) { throw "No checksum entry for $ZipName in SHA256SUMS" }

    $Actual = (Get-FileHash -Path $ZipPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($Actual -ne $Expected) {
        throw "Checksum mismatch: expected $Expected, got $Actual"
    }
    Write-Host "  checksum ok"

    Expand-Archive -Path $ZipPath -DestinationPath $Tmp -Force

    $BinDir = Join-Path $Prefix "bin"
    New-Item -ItemType Directory -Path $BinDir -Force | Out-Null

    Copy-Item -Path (Join-Path $Tmp "$Name\bin\capybara.exe") -Destination (Join-Path $BinDir "capybara.exe") -Force
    $McpSrc = Join-Path $Tmp "$Name\bin\capybara-mcp.exe"
    if (Test-Path $McpSrc) {
        Copy-Item -Path $McpSrc -Destination (Join-Path $BinDir "capybara-mcp.exe") -Force
    }

    $UserPath = [Environment]::GetEnvironmentVariable("Path", "User")
    if (-not $UserPath) { $UserPath = "" }
    $Parts = $UserPath -split ";" | Where-Object { $_ -ne "" }
    if ($Parts -notcontains $BinDir) {
        $NewPath = ($Parts + $BinDir) -join ";"
        [Environment]::SetEnvironmentVariable("Path", $NewPath, "User")
        $env:Path = "$BinDir;$env:Path"
        Write-Host "  added $BinDir to user PATH"
    }

    Write-Host ""
    Write-Host "installed $BinDir\capybara.exe"
    & (Join-Path $BinDir "capybara.exe") version
    Write-Host ""
    Write-Host "next:"
    Write-Host "  capybara doctor"
    Write-Host "  capybara start           # uses QEMU+WHPX or WSL2 (--backend wsl)"
    Write-Host "  capybara mcp --print-config"
} finally {
    Remove-Item -Recurse -Force $Tmp -ErrorAction SilentlyContinue
}
