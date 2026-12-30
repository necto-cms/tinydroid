# Run only on a disposable Windows test account (e.g. GitHub Actions).
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script = Join-Path $PSScriptRoot '..\..\host\win\ApkExplorer.ps1'
$root = [Microsoft.Win32.Registry]::CurrentUser
$verb = 'Software\Classes\SystemFileAssociations\.apk\shell\Necto.Tinydroid.Open'
$defaultKey = 'Software\Classes\.apk'
$userChoice = 'Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.apk\UserChoice'
$fixture = Join-Path ([IO.Path]::GetTempPath()) ("Tinydroid test [space] " + [Guid]::NewGuid())
$exe = Join-Path $fixture 'tinydroid-v0.11.5.exe'
$next = Join-Path $fixture 'tinydroid-v0.11.6.exe'

function Read-Value($Path, $Name) {
    $key = $root.OpenSubKey($Path)
    if ($null -eq $key) { return $null }
    try { return $key.GetValue($Name, $null) } finally { $key.Dispose() }
}
function Assert($Condition, $Message) {
    if (-not $Condition) { throw $Message }
}
function Assert-Rejected([scriptblock] $Operation) {
    $rejected = $false
    try { & $Operation } catch { $rejected = $true }
    Assert $rejected 'Expected operation to fail'
}
function Assert-Missing {
    $key = $root.OpenSubKey($verb)
    if ($null -ne $key) { $key.Dispose(); throw 'Menu key unexpectedly exists' }
}

Assert-Missing
$beforeDefault = Read-Value $defaultKey ''
$beforeChoice = Read-Value $userChoice 'ProgId'
try {
    [IO.Directory]::CreateDirectory((Join-Path $fixture 'image\system')) | Out-Null
    Copy-Item -LiteralPath "$env:SystemRoot\System32\cmd.exe" -Destination $exe
    $packagedScript = Join-Path $fixture 'ApkExplorer.ps1'
    [IO.File]::Copy((Resolve-Path -LiteralPath $script).Path, $packagedScript)
    & $packagedScript Install
    Assert ((Read-Value "$verb\command" '') -ceq ('"{0}" "%1"' -f $exe)) 'Automatic discovery failed'
    & $packagedScript Uninstall
    [IO.File]::Copy($exe, $next)
    Assert-Rejected { & $packagedScript Install }
    Assert-Missing

    Assert-Rejected { & $script Install -Executable (Join-Path $fixture 'missing.exe') }
    Assert-Missing
    & $script Install -Executable $exe
    Assert ((Read-Value $verb '') -ceq 'Open with Tinydroid') 'Incorrect menu title'
    Assert ((Read-Value $verb 'MultiSelectModel') -ceq 'Single') 'Incorrect selection model'
    Assert ((Read-Value "$verb\command" '') -ceq ('"{0}" "%1"' -f $exe)) 'Executable or file argument not quoted'
    Assert ((Read-Value $verb 'Icon') -ceq ('"{0}",0' -f $exe)) 'Incorrect icon'
    & $script Install -Executable $exe
    & $script Install -Executable $next
    Assert ((Read-Value "$verb\command" '') -ceq ('"{0}" "%1"' -f $next)) 'Update did not replace executable path'
    & $script Uninstall
    & $script Uninstall
    Assert-Missing

    $key = $root.CreateSubKey($verb)
    try { $key.SetValue('', 'Unrelated menu') } finally { $key.Dispose() }
    Assert-Rejected { & $script Install -Executable $exe }
    Assert-Rejected { & $script Uninstall }
    Assert ((Read-Value $verb '') -ceq 'Unrelated menu') 'Unowned menu was modified'
    Assert ((Read-Value $defaultKey '') -ceq $beforeDefault) 'Default association changed'
    Assert ((Read-Value $userChoice 'ProgId') -ceq $beforeChoice) 'UserChoice changed'
    Write-Host 'PASS: registration, quoting, repeat install, update, uninstall, collision, and unchanged default association'
} finally {
    $root.DeleteSubKeyTree($verb, $false)
    Remove-Item -LiteralPath $fixture -Recurse -Force -ErrorAction SilentlyContinue
}
