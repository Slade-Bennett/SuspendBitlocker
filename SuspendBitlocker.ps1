<#
.SYNOPSIS
    Suspends BitLocker on one or more Windows machines for a set number of reboots.

.DESCRIPTION
    Checks that each machine can be reached, suspends BitLocker on its Windows drive
    and confirms that it worked. Other BitLocker drives are left protected unless
    -AllDrives is used, because Windows does not turn their protection back on by itself.

.PARAMETER ComputerName
    The machine to suspend BitLocker on. Defaults to this machine.

.PARAMETER ComputerList
    Several machine names, or the path to a text file with one name per line.

.PARAMETER RebootCount
    Reboots before protection comes back on the Windows drive, 1 to 15. Defaults to 1.

.PARAMETER AllDrives
    Also suspends the other BitLocker drives. They stay suspended until you resume them.

.PARAMETER DelaySeconds
    Waits this long before it starts, up to 24 hours.

.PARAMETER EnableLogging
    Writes a detailed log file.

.PARAMETER LogPath
    Folder for the log file. It has to exist. Defaults to your Documents folder.

.PARAMETER Help
    Shows the help.

.EXAMPLE
    .\SuspendBitlocker.ps1 -RebootCount 2

.EXAMPLE
    .\SuspendBitlocker.ps1 -ComputerList PC01,PC02 -RebootCount 1 -WhatIf

.EXAMPLE
    .\SuspendBitlocker.ps1 -ComputerList C:\IT\computers.txt -EnableLogging

.NOTES
    Requires Windows, administrator rights on every machine and WinRM on remote ones.
#>

#Requires -Version 4.0

[CmdletBinding(DefaultParameterSetName = 'Single', SupportsShouldProcess = $true)]
param(
    [Parameter(ParameterSetName = 'Single')]
    [string]$ComputerName = $env:COMPUTERNAME,

    [Parameter(Mandatory = $true, ParameterSetName = 'Multiple')]
    [string[]]$ComputerList,

    [ValidateRange(1, 15)]
    [int]$RebootCount = 1,

    [switch]$AllDrives,

    [ValidateRange(0, 86400)]
    [int]$DelaySeconds = 0,

    [switch]$EnableLogging,

    [string]$LogPath = [Environment]::GetFolderPath('MyDocuments'),

    [switch]$Help
)

#region Functions

function Show-Help {
    Write-Host ""
    Write-Host "  SuspendBitlocker.ps1" -ForegroundColor Cyan
    Write-Host "  Suspends BitLocker on one or more Windows machines for a set number of reboots" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  USAGE:" -ForegroundColor Yellow
    Write-Host "    .\SuspendBitlocker.ps1 -RebootCount 1                               This machine"
    Write-Host "    .\SuspendBitlocker.ps1 -ComputerName PC01                           One remote machine"
    Write-Host "    .\SuspendBitlocker.ps1 -ComputerList PC01,PC02                      Several machines"
    Write-Host "    .\SuspendBitlocker.ps1 -ComputerList C:\IT\computers.txt            A list in a file"
    Write-Host ""
    Write-Host "  OPTIONS:" -ForegroundColor Yellow
    Write-Host "    -RebootCount <1-15>      Reboots before protection comes back (default: 1)"
    Write-Host "    -AllDrives               Also suspend drives other than the Windows drive."
    Write-Host "                             They stay suspended until you resume them"
    Write-Host "    -WhatIf                  Show what would happen without changing anything"
    Write-Host "    -DelaySeconds <seconds>  Wait before starting, up to 24 hours"
    Write-Host "    -EnableLogging           Write a log file"
    Write-Host "    -LogPath <folder>        Folder for the log (default: Documents)"
    Write-Host "    -Help                    Show this help"
    Write-Host ""
    Write-Host "  EXIT CODES:" -ForegroundColor Yellow
    Write-Host "    0  Every machine is suspended, or had nothing to suspend"
    Write-Host "    1  At least one machine failed, or the script could not start"
    Write-Host ""
}

# Shows a message and writes it to the log. -LogOnly keeps it off the screen.
function Write-Message {
    param(
        [string]$Message,
        [ValidateSet('Info', 'Warning', 'Error', 'Success')]
        [string]$Level = 'Info',
        [switch]$LogOnly
    )

    if ($script:LogFile) {
        $line = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] [$Level] $Message"
        # The log is still wanted during -WhatIf
        Add-Content -LiteralPath $script:LogFile -Value $line -WhatIf:$false -Confirm:$false
    }
    if (-not $LogOnly) {
        $color = @{ Info = 'White'; Warning = 'Yellow'; Error = 'Red'; Success = 'Green' }[$Level]
        Write-Host $Message -ForegroundColor $color
    }
}

function Test-Administrator {
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-IsLocal {
    param([string]$Computer)

    return $Computer -in 'localhost', '.', '127.0.0.1', '::1', $env:COMPUTERNAME -or $Computer -like "$env:COMPUTERNAME.*"
}

# Runs a script block on the target, directly when that is this machine
function Invoke-OnTarget {
    param([string]$Computer, [scriptblock]$ScriptBlock, [object[]]$ArgumentList)

    if (Test-IsLocal $Computer) {
        return & $ScriptBlock @ArgumentList
    }
    return Invoke-Command -ComputerName $Computer -ScriptBlock $ScriptBlock -ArgumentList $ArgumentList -ErrorAction Stop
}

# Returns why the machine can't be used, or nothing when it can
function Get-ConnectionProblem {
    param([string]$Computer)

    if (Test-IsLocal $Computer) { return }

    try {
        $null = [System.Net.Dns]::GetHostAddresses($Computer)
    }
    catch {
        return "The name could not be found: $($_.Exception.Message)"
    }

    try {
        $answered = Test-Connection -ComputerName $Computer -Count 2 -Quiet -ErrorAction Stop
    }
    catch {
        return "The ping failed: $($_.Exception.Message)"
    }
    if (-not $answered) { return "No answer to a ping. The machine may be off, or its firewall may block ping" }

    try {
        $null = Test-WSMan -ComputerName $Computer -ErrorAction Stop
    }
    catch {
        return "WinRM is not available: $($_.Exception.Message)"
    }
}

# Returns the computer names to work on, or throws with what is wrong with the list
function Resolve-ComputerList {
    param([string[]]$List)

    $names = $List
    if ($List.Count -eq 1) {
        if (Test-Path -LiteralPath $List[0] -PathType Leaf) {
            $names = @(Get-Content -LiteralPath $List[0] -ErrorAction Stop)
        }
        elseif ($List[0] -match '[\\/]|\.(txt|csv)$') {
            throw "List file not found: $($List[0])"
        }
    }

    $seen = @{}
    $result = foreach ($name in $names) {
        $name = "$name".Trim()
        if ($name -and -not $seen.ContainsKey($name)) {
            $seen[$name] = $true
            $name
        }
    }
    if (-not $result) { throw "The list has no computer names in it" }
    return $result
}

# Suspends BitLocker on one machine. Returns 'Suspended', 'Nothing' or 'Failed'.
function Suspend-Machine {
    param([string]$Computer, [int]$Reboots, [bool]$IncludeData)

    $problem = Get-ConnectionProblem $Computer
    if ($problem) {
        Write-Message "  FAILED: $problem" -Level Error
        return 'Failed'
    }

    # Read on the target, so the values arrive as plain text
    $readDrives = {
        Get-BitLockerVolume -ErrorAction Stop | ForEach-Object {
            [PSCustomObject]@{
                MountPoint = "$($_.MountPoint)"
                IsWindows  = "$($_.VolumeType)" -eq 'OperatingSystem'
                Protection = "$($_.ProtectionStatus)"
                Encrypted  = "$($_.VolumeStatus)" -ne 'FullyDecrypted'
                Locked     = "$($_.LockStatus)" -eq 'Locked'
            }
        }
    }
    try {
        $drives = @(Invoke-OnTarget $Computer $readDrives)
    }
    catch {
        Write-Message "  FAILED: BitLocker could not be read: $($_.Exception.Message)" -Level Error
        return 'Failed'
    }

    $checkReboot = {
        (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
        (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
    }
    try {
        if (Invoke-OnTarget $Computer $checkReboot) {
            Write-Message "  WARNING: Windows is waiting for a reboot, which uses up one of the $Reboots" -Level Warning
        }
    }
    catch {
        Write-Message "  Pending reboot check failed: $($_.Exception.Message)" -Level Warning -LogOnly
    }

    # Windows can only count reboots for its own drive, so other drives are resumed by hand
    $suspendDrive = {
        param($MountPoint, $RebootCount)
        $options = @{ MountPoint = $MountPoint; ErrorAction = 'Stop' }
        if ($RebootCount -gt 0) { $options.RebootCount = $RebootCount }
        $null = Suspend-BitLocker @options
        "$((Get-BitLockerVolume -MountPoint $MountPoint -ErrorAction Stop).ProtectionStatus)"
    }

    $suspended = 0
    $failed = 0
    foreach ($drive in $drives) {
        $name = $drive.MountPoint

        if (-not $drive.IsWindows -and -not $IncludeData) {
            if ($drive.Protection -eq 'On') {
                Write-Message "  $name left protected (use -AllDrives to include it)"
            }
            continue
        }
        if ($drive.Locked) {
            Write-Message "  $name FAILED: the drive is locked" -Level Error
            $failed++
            continue
        }
        if ($drive.Protection -ne 'On') {
            if ($drive.Encrypted) {
                Write-Message "  $name is already suspended. Its reboot count was not changed" -Level Warning
            }
            else {
                Write-Message "  $name does not use BitLocker"
            }
            continue
        }

        $count = 0
        $until = 'until you resume it'
        if ($drive.IsWindows) {
            $count = $Reboots
            $until = "for $Reboots reboot(s)"
        }
        if (-not $PSCmdlet.ShouldProcess("$Computer $name", "Suspend BitLocker $until")) { continue }

        try {
            $status = @(Invoke-OnTarget $Computer $suspendDrive @($name, $count))[-1]
            if ($status -ne 'Off') { throw "protection is still on" }
            Write-Message "  $name suspended $until" -Level Success
            $suspended++
        }
        catch {
            Write-Message "  $name FAILED: $($_.Exception.Message)" -Level Error
            $failed++
        }
    }

    if ($failed) { return 'Failed' }
    if ($suspended) { return 'Suspended' }
    if (-not $WhatIfPreference) { Write-Message "  Nothing to suspend" -Level Warning }
    return 'Nothing'
}

#endregion

#region Main

if ($Help -or $PSBoundParameters.Count -eq 0) {
    Show-Help
    exit 0
}

# $IsWindows only exists in PowerShell 6 and later
if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    Write-Message "ERROR: BitLocker is only available on Windows" -Level Error
    exit 1
}

if (-not (Test-Administrator)) {
    Write-Message "ERROR: Run PowerShell as administrator and try again" -Level Error
    exit 1
}

if ($EnableLogging) {
    if (-not (Test-Path -LiteralPath $LogPath -PathType Container)) {
        Write-Message "ERROR: Log folder not found: $LogPath" -Level Error
        exit 1
    }
    $script:LogFile = Join-Path $LogPath "SuspendBitlocker_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
    Write-Message "Log file: $script:LogFile"
}

try {
    if ($PSCmdlet.ParameterSetName -eq 'Multiple') { $computers = @(Resolve-ComputerList $ComputerList) }
    else { $computers = @(Resolve-ComputerList @($ComputerName, '')) }
}
catch {
    Write-Message "ERROR: $($_.Exception.Message)" -Level Error
    exit 1
}

Write-Message "Machines: $($computers.Count) | Reboots: $RebootCount | All drives: $([bool]$AllDrives)"

if ($DelaySeconds -gt 0 -and -not $WhatIfPreference) {
    Write-Message "Waiting $DelaySeconds seconds. Press Ctrl+C to cancel" -Level Warning
    $start = Get-Date
    while (($elapsed = ((Get-Date) - $start).TotalSeconds) -lt $DelaySeconds) {
        $left = [math]::Ceiling($DelaySeconds - $elapsed)
        Write-Progress -Activity "Waiting before suspending BitLocker" -Status "$left seconds left" -PercentComplete ($elapsed / $DelaySeconds * 100)
        Start-Sleep -Seconds 1
    }
    Write-Progress -Activity "Waiting before suspending BitLocker" -Completed
}

$counts = @{ Suspended = 0; Nothing = 0; Failed = 0 }
foreach ($computer in $computers) {
    Write-Message ""
    Write-Message $computer
    $counts[(Suspend-Machine -Computer $computer -Reboots $RebootCount -IncludeData $AllDrives)]++
}

Write-Message ""
if ($WhatIfPreference) {
    Write-Message "Preview only. Nothing was changed" -Level Warning
}
else {
    $level = 'Success'
    if ($counts.Failed) { $level = 'Error' }
    Write-Message "Summary: $($counts.Suspended) suspended, $($counts.Nothing) with nothing to suspend, $($counts.Failed) failed" -Level $level
}

if ($counts.Failed) { exit 1 }
exit 0

#endregion
