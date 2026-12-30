param(
    [string]$Tag,
    [string]$Image,
    [string]$TmpDir
)

$ErrorActionPreference = 'Stop'
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Ouvre PowerShell en tant qu’administrateur.'
}

$python = Get-Command py.exe -ErrorAction SilentlyContinue
$pyFlags = @('-3')
if ($python) {
    & $python.Source @pyFlags -c 'import lzma, ssl' 2>$null
    if ($LASTEXITCODE -ne 0) { $python = $null }
}
if (-not $python) {
    $candidates = @(
        "$env:LOCALAPPDATA\Programs\Python\Python313\python.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python312\python.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python311\python.exe",
        "$env:ProgramFiles\Python313\python.exe",
        "$env:ProgramFiles\Python312\python.exe",
        "$env:ProgramFiles\Python311\python.exe",
        (Get-Command python.exe -ErrorAction SilentlyContinue).Source
    )
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate) -and $candidate -notlike '*\WindowsApps\*') {
            & $candidate -c 'import lzma, ssl' 2>$null
            if ($LASTEXITCODE -eq 0) {
                $python = Get-Command $candidate
                $pyFlags = @()
                break
            }
        }
    }
}
if (-not $python) {
    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $winget) { throw 'Installe Python 3 depuis python.org, puis relance le script.' }
    $answer = Read-Host 'Python 3 est requis. Installer Python 3.13 avec WinGet ? [o/N]'
    if ($answer -notin @('o', 'oui')) { return }
    & $winget.Source install --id Python.Python.3.13 --exact --source winget --scope user
    if ($LASTEXITCODE -ne 0) { throw 'L’installation de Python a échoué.' }
    $installed = "$env:LOCALAPPDATA\Programs\Python\Python313\python.exe"
    if (-not (Test-Path -LiteralPath $installed)) {
        throw 'Python 3.13 introuvable après installation. Rouvre PowerShell et relance le script.'
    }
    $python = Get-Command $installed
    $pyFlags = @()
}

$scriptArgs = @()
if ($Tag) { $scriptArgs += @('--tag', $Tag) }
if ($Image) { $scriptArgs += @('--image', $Image) }
if ($TmpDir) { $scriptArgs += @('--tmp-dir', $TmpDir) }

$local = if ($PSScriptRoot) { Join-Path $PSScriptRoot 'flash_usb.py' } else { $null }
if ($local -and (Test-Path -LiteralPath $local)) {
    & $python.Source @pyFlags $local @scriptArgs
    exit $LASTEXITCODE
}

$file = [System.IO.Path]::GetTempFileName()
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -UseBasicParsing `
        -Uri 'https://raw.githubusercontent.com/selimawn/tarkin-linux/main/installer/flash_usb.py' `
        -OutFile $file
    & $python.Source @pyFlags $file @scriptArgs
    exit $LASTEXITCODE
} finally {
    Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
}
