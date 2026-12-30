# Register a per-user, optional Explorer action for APK files. No runtime
# process, default association, elevation or machine-wide setting is needed.
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Install', 'Uninstall')]
    [string] $Action,

    [string] $Executable
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$verb = 'Software\Classes\SystemFileAssociations\.apk\shell\Necto.Tinydroid.Open'
$ownerName = 'NectoTinydroidOwner'
$owner = 'necto-cms/tinydroid'
$root = [Microsoft.Win32.Registry]::CurrentUser

function Resolve-TinydroidExecutable {
    param([string] $Path)
    if (-not $Path) {
        $candidates = @(Get-ChildItem -LiteralPath $PSScriptRoot -File |
            Where-Object { $_.Name -eq 'tinydroid.exe' -or $_.Name -like 'tinydroid-v*.exe' })
        if ($candidates.Count -ne 1) {
            throw 'Expected exactly one Tinydroid executable next to this script. Specify -Executable with the desired full path.'
        }
        $Path = $candidates[0].FullName
    }
    $file = Get-Item -LiteralPath $Path
    if ($file -isnot [System.IO.FileInfo] -or
        ($file.Name -ne 'tinydroid.exe' -and $file.Name -notlike 'tinydroid-v*.exe')) {
        throw 'Select tinydroid.exe or tinydroid-v<version>.exe.'
    }
    # The shell command is a template. Reject percent signs in the program path
    # instead of letting Explorer interpret them as command placeholders.
    if ($file.FullName.Contains('%')) {
        throw 'The Tinydroid executable path must not contain a percent sign.'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $file.DirectoryName 'image\system') -PathType Container)) {
        throw 'Extract the complete Tinydroid ZIP first: image\system must be next to the executable.'
    }
    return $file.FullName
}

function Assert-Owned {
    param([Microsoft.Win32.RegistryKey] $Key)
    if ($Key.GetValue($ownerName, '') -cne $owner) {
        throw 'A different registration already uses this menu identifier. Nothing was changed.'
    }
}

if ($Action -eq 'Uninstall') {
    if ($Executable) { throw '-Executable is only used with Install.' }
    $key = $root.OpenSubKey($verb)
    if ($null -ne $key) {
        try { Assert-Owned $key } finally { $key.Dispose() }
        $root.DeleteSubKeyTree($verb, $false)
    }
    Write-Host 'Open with Tinydroid removed (if present). APK defaults and app data were not changed.'
} else {
    $exe = Resolve-TinydroidExecutable $Executable
    $command = '"{0}" "%1"' -f $exe
    $key = $root.OpenSubKey($verb, $true)
    $created = $false
    try {
        if ($null -eq $key) {
            $key = $root.CreateSubKey($verb)
            $created = $true
            $key.SetValue($ownerName, $owner, [Microsoft.Win32.RegistryValueKind]::String)
        } else {
            Assert-Owned $key
        }

        # A secondary verb, not an Open/default association. Restrict multi-select
        # to a single APK; the native runtime already handles single-device launch.
        $key.SetValue('', 'Open with Tinydroid', [Microsoft.Win32.RegistryValueKind]::String)
        $key.SetValue('MultiSelectModel', 'Single', [Microsoft.Win32.RegistryValueKind]::String)
        $key.SetValue('Icon', ('"{0}",0' -f $exe), [Microsoft.Win32.RegistryValueKind]::String)
        $commandKey = $key.CreateSubKey('command')
        try {
            $commandKey.SetValue('', $command, [Microsoft.Win32.RegistryValueKind]::String)
        } finally {
            $commandKey.Dispose()
        }
    } catch {
        if ($null -ne $key) { $key.Dispose(); $key = $null }
        if ($created) { $root.DeleteSubKeyTree($verb, $false) }
        throw
    } finally {
        if ($null -ne $key) { $key.Dispose() }
    }
    Write-Host "Open with Tinydroid installed for this Windows user: $exe"
}

# Notify Explorer without restarting it. If notification is unavailable (e.g.
# restricted PowerShell language mode), the registration is still valid.
try {
    if (-not ('Necto.Tinydroid.ShellNotification' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace Necto.Tinydroid {
    public static class ShellNotification {
        [DllImport("shell32.dll")]
        public static extern void SHChangeNotify(uint eventId, uint flags, IntPtr item1, IntPtr item2);
    }
}
'@
    }
    [Necto.Tinydroid.ShellNotification]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)
} catch {
    Write-Warning 'Explorer could not be notified; the menu may take time to refresh.'
}
