[CmdletBinding()]
param(
    [switch] $Apply,

    [switch] $RemoveUnresolved,

    [string] $BackupDir = "$env:USERPROFILE\Desktop"
)

$ErrorActionPreference = "Stop"

function Test-IsAdministrator
{
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function NormalizePathEntry
{
    param(
        [Parameter(Mandatory)]
        [string] $PathEntry
    )

    $p = $PathEntry.Trim().Trim('"').Trim()

    if ($p.Length -eq 0)
    {
        return ""
    }

    $expanded = [Environment]::ExpandEnvironmentVariables($p)

    try
    {
        $full = [System.IO.Path]::GetFullPath($expanded)
    } catch
    {
        $full = $expanded
    }

    # Normalize separators for comparison only.
    $full = $full.Replace("/", "\")

    # Do not turn C:\ into C:
    if ($full -match '^[A-Za-z]:\\$')
    {
        return $full
    }

    return $full.TrimEnd("\")
}

function Send-EnvironmentChangedBroadcast
{
    # Tells apps that environment variables changed.
    # Already-running apps may still need restart, but this helps new processes
    $signature = @"
[DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
public static extern IntPtr SendMessageTimeout(
    IntPtr hWnd,
    uint Msg,
    UIntPtr wParam,
    string lParam,
    uint fuFlags,
    uint uTimeout,
    out UIntPtr lpdwResult
);
"@

    try
    {
        Add-Type -MemberDefinition $signature -Name "Win32SendMessageTimeout" -Namespace "Native" -ErrorAction Stop
    } catch
    {
        # Type may already exist in this session
    }

    $HWND_BROADCAST = [IntPtr] 0xffff
    $WM_SETTINGCHANGE = 0x001A
    $SMTO_ABORTIFHUNG = 0x0002
    $result = [UIntPtr]::Zero

    [Native.Win32SendMessageTimeout]::SendMessageTimeout(
        $HWND_BROADCAST,
        $WM_SETTINGCHANGE,
        [UIntPtr]::Zero,
        "Environment",
        $SMTO_ABORTIFHUNG,
        5000,
        [ref] $result
    ) | Out-Null
}

$scope = "Machine"

$originalPath = [Environment]::GetEnvironmentVariable("Path", $scope)

if ($null -eq $originalPath)
{
    Write-Error "Machine PATH is null."
}

$originalEntries = $originalPath -split ";"

$seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$kept = [System.Collections.Generic.List[string]]::new()
$removed = [System.Collections.Generic.List[object]]::new()
$warnings = [System.Collections.Generic.List[object]]::new()

for ($i = 0; $i -lt $originalEntries.Count; $i++)
{
    $raw = $originalEntries[$i]
    $entryNumber = $i + 1

    $trimmed = $raw.Trim()

    if ([string]::IsNullOrWhiteSpace($trimmed))
    {
        $removed.Add([pscustomobject]@{
                Index    = $entryNumber
                Reason   = "Empty entry"
                Entry    = $raw
                Expanded = ""
            })
        continue
    }

    # PATH entries should not be quoted. Dequote safely.
    $entry = $trimmed.Trim('"').Trim()

    if ([string]::IsNullOrWhiteSpace($entry))
    {
        $removed.Add([pscustomobject]@{
                Index    = $entryNumber
                Reason   = "Empty after trimming quotes"
                Entry    = $raw
            })
        continue
    }

    $expanded = [Environment]::ExpandEnvironmentVariables($entry)
    $hasUnresolvedEnvVar = $expanded -match "%[^%]+%"

    $compareKey = NormalizePathEntry -PathEntry $entry

    if ($seen.Contains($compareKey))
    {
        $removed.Add([pscustomobject]@{
                Index    = $entryNumber
                Reason   = "Duplicate"
                Entry    = $entry
            })
        continue
    }

    if ($hasUnresolvedEnvVar -and -not $RemoveUnresolved)
    {
        $kept.Add($entry)
        [void] $seen.Add($compareKey)

        $warnings.Add([pscustomobject]@{
                Index    = $entryNumber
                Reason   = "Contains unresolved environment variable"
                Entry    = $entry
            })

        continue
    }

    if (-not (Test-Path -LiteralPath $expanded -PathType Container))
    {
        $removed.Add([pscustomobject]@{
                Index    = $entryNumber
                Reason   = "Doesn't exist"
                Entry    = $entry
            })
        continue
    }

    $kept.Add($entry)
    [void] $seen.Add($compareKey)
}

$newPath = ($kept -join ";")

$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$backupFile = Join-Path $BackupDir "debloat-PATH-backup-$timestamp.txt"
$reportFile = Join-Path $BackupDir "debloat-PATH-clean-report-$timestamp.txt"

$summary = [pscustomobject]@{
    Scope              = $scope
    OriginalEntries    = $originalEntries.Count
    KeptEntries        = $kept.Count
    RemovedEntries     = $removed.Count
    WarningEntries     = $warnings.Count
    OriginalCharLength = $originalPath.Length
    NewCharLength      = $newPath.Length
    Apply              = [bool] $Apply
}

Write-Host ""
Write-Host "Summary"
Write-Host "-------"
$summary | Format-List

if ($warnings.Count -gt 0)
{
    Write-Host ""
    Write-Host "Warnings / kept suspicious entries"
    Write-Host "-----------------------------------"
    $warnings | Format-Table Index, Reason, Entry -AutoSize -Wrap
}

if ($removed.Count -gt 0)
{
    Write-Host ""
    Write-Host "Entries that will be removed"
    Write-Host "----------------------------"
    $removed | Format-Table Index, Reason, Entry -AutoSize -Wrap
} else
{
    Write-Host ""
    Write-Host "No entries need removal."
}

$report = @()
if ($Apply)
{
    $report += "Debloat PATH cleanup report"
    $report += "Timestamp: $timestamp"
    $report += ""
    $report += "Summary:"
    $report += ($summary | Format-List | Out-String)
    $report += ""
    $report += "Warnings / kept suspicious entries:"
    $report += ($warnings | Format-Table Index, Reason, Entry -AutoSize -Wrap | Out-String)
    $report += ""
    $report += "Removed entries:"
    $report += ($removed | Format-Table Index, Reason, Entry -AutoSize -Wrap | Out-String)

    if (-not (Test-Path -LiteralPath $BackupDir -PathType Container))
    {
        Write-Error "BackupDir does not exist: $BackupDir"
    }

    $report | Set-Content -LiteralPath $reportFile -Encoding UTF8

    Write-Host ""
    Write-Host "Report written to:"
    Write-Host $reportFile
}

if (-not $Apply)
{
    Write-Host ""
    Write-Host "Dry run only. Machine PATH was not changed."
    Write-Host "To apply, run from Administrator PowerShell:"
    Write-Host ".\debloat-PATH.ps1 -Apply"
    Write-Host ""
    Write-Host "To also remove unresolved-variable entries like %CLion%, run:"
    Write-Host ".\debloat-PATH.ps1 -Apply -RemoveUnresolved"
    Write-Host ""
    Write-Host "By default, backup will be here: $env:USERPROFILE\Desktop"
    exit 0
}

if (-not (Test-IsAdministrator))
{
    Write-Error "You used -Apply, but this PowerShell is not running as Administrator. Refusing to modify Machine PATH."
}

$originalPath | Set-Content -LiteralPath $backupFile -Encoding UTF8 -NoNewline

Write-Host ""
if ($Apply)
{
    Write-Host "Backup written to:"
    Write-Host $backupFile
}

[Environment]::SetEnvironmentVariable("Path", $newPath, $scope)
Send-EnvironmentChangedBroadcast

Write-Host ""
Write-Host "Machine PATH updated."
