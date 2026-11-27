# Install the Windows SDK pinned in Chromium's vs_toolchain.py.
param([Parameter(Mandatory)] [string] $VsToolchain)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$version = (Select-String -Path $VsToolchain -Pattern "^SDK_VERSION = '(.*)'$").Matches[0].Groups[1].Value
$kits = if ($env:WINDOWSSDKDIR) { $env:WINDOWSSDKDIR } else { "${env:ProgramFiles(x86)}\Windows Kits\10" }
$parts = "Include\$version\um\Windows.h", "Lib\$version\um\arm64\kernel32.lib",
    "Debuggers\x64\dbghelp.dll", "Debuggers\arm64\dbghelp.dll"
function Installed { -not ($parts | Where-Object { -not (Test-Path (Join-Path $kits $_)) }) }
if (Installed) {
    "Windows SDK $version is installed"
    exit 0
}

# Microsoft lists SDK servicing releases newest first.
$build = $version.Split('.')[2]
$page = (Invoke-WebRequest -UseBasicParsing 'https://learn.microsoft.com/en-us/windows/apps/windows-sdk/downloads?accept=text/markdown').Content
$line = $page -split "`n" | Where-Object { $_ -match "\(10\.0\.$build\.\d+\)" } | Select-Object -First 1
if ($line -notmatch '\[Installer\]\((?:https:)?//go\.microsoft\.com/([^)]*)\)') {
    throw "Microsoft lists no installer for Windows SDK $version"
}
$url = "https://go.microsoft.com/$($Matches[1])"

$installer = Join-Path ([IO.Path]::GetTempPath()) "winsdksetup-$version.exe"
Invoke-WebRequest -UseBasicParsing $url -OutFile $installer
$signature = Get-AuthenticodeSignature $installer
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
    throw "The installer at $url isn't signed by Microsoft"
}
"Installing Windows SDK $version from $url"
$setup = Start-Process $installer -Wait -PassThru -ArgumentList '/features',
    'OptionId.DesktopCPPx64', 'OptionId.DesktopCPParm64', 'OptionId.WindowsDesktopDebuggers',
    '/quiet', '/norestart', '/ceip', 'off'
# Exit code 3010 indicates success pending a restart.
if ($setup.ExitCode -notin 0, 3010) { throw "The Windows SDK installer failed ($($setup.ExitCode))" }
if (-not (Installed)) { throw "The Windows SDK installer left out parts the build needs" }
