# Tests for SuspendBitlocker.ps1. Stand-ins replace the BitLocker and remoting commands, so no
# real drive or machine is touched. Needs Windows, administrator rights and Pester 5:
#   Invoke-Pester tests

BeforeAll {
    $script:Path = Join-Path (Split-Path $PSScriptRoot) 'SuspendBitlocker.ps1'
    # An address that isn't treated as this machine, and needs no DNS
    $script:Remote = '127.0.0.2'

    function global:Get-BitLockerVolume {
        [CmdletBinding()] param($MountPoint)
        if ($global:T.NoBitLocker) { throw 'BitLocker is not installed' }
        $global:T.Drives | Where-Object { -not $MountPoint -or $_.MountPoint -eq $MountPoint }
    }
    function global:Suspend-BitLocker {
        [CmdletBinding()] param($MountPoint, $RebootCount)
        if ($MountPoint -eq $global:T.FailOn) { throw 'Access is denied' }
        $global:T.Calls += "$MountPoint/$RebootCount"
        $drive = $global:T.Drives | Where-Object { $_.MountPoint -eq $MountPoint }
        if ($MountPoint -ne $global:T.Ignore) { $drive.ProtectionStatus = 'Off' }
        $drive   # the real command returns the drive too
    }
    function global:Invoke-Command {
        [CmdletBinding()] param($ComputerName, $ScriptBlock, $ArgumentList)
        $global:T.Remote += $ComputerName
        & $ScriptBlock @ArgumentList
    }
    function global:Test-Connection { [CmdletBinding()] param($ComputerName, $Count, [switch]$Quiet) -not $global:T.NoPing }
    function global:Test-WSMan { [CmdletBinding()] param($ComputerName) if ($global:T.NoWinRM) { throw 'Connection refused' } }

    function New-Drive($MountPoint, $Type = 'Data', $Protection = 'On', $Status = 'FullyEncrypted', $Lock = 'Unlocked') {
        [PSCustomObject]@{ MountPoint = $MountPoint; VolumeType = $Type; ProtectionStatus = $Protection; VolumeStatus = $Status; LockStatus = $Lock }
    }
    function Invoke-Script([hashtable]$Options) {
        $output = & $script:Path @Options *>&1 | Out-String
        [PSCustomObject]@{ ExitCode = $LASTEXITCODE; Output = $output; Calls = $global:T.Calls -join ',' }
    }
}

AfterAll {
    'Get-BitLockerVolume', 'Suspend-BitLocker', 'Invoke-Command', 'Test-Connection', 'Test-WSMan' |
        ForEach-Object { Remove-Item "function:$_" }
    Remove-Variable T -Scope Global -ErrorAction SilentlyContinue
}

Describe 'SuspendBitlocker' {
    BeforeEach {
        $global:T = @{ Drives = @((New-Drive 'C:' 'OperatingSystem')); Calls = @(); Remote = @() }
    }

    Context 'choosing drives' {
        It 'suspends the Windows drive for the given number of reboots' {
            $r = Invoke-Script @{ RebootCount = 2 }
            $r.ExitCode | Should -Be 0
            $r.Calls | Should -Be 'C:/2'
        }
        It 'leaves other drives protected and says so' {
            $global:T.Drives += New-Drive 'D:'
            $r = Invoke-Script @{ RebootCount = 1 }
            $r.Calls | Should -Be 'C:/1'
            $r.Output | Should -Match 'D: left protected'
        }
        It 'suspends other drives with -AllDrives, without a reboot count' {
            $global:T.Drives += New-Drive 'D:'
            $r = Invoke-Script @{ RebootCount = 3; AllDrives = $true }
            $r.Calls | Should -Be 'C:/3,D:/'
            $r.Output | Should -Match 'D: suspended until you resume it'
        }
    }

    Context 'nothing to suspend' {
        It 'does not count <Name> as a failure' -TestCases @(
            @{ Name = 'an already suspended drive'; Protection = 'Off'; Status = 'FullyEncrypted'; Text = 'already suspended' }
            @{ Name = 'an unencrypted drive'; Protection = 'Off'; Status = 'FullyDecrypted'; Text = 'does not use BitLocker' }
        ) {
            $global:T.Drives = @((New-Drive 'C:' 'OperatingSystem' $Protection $Status))
            $r = Invoke-Script @{ RebootCount = 1 }
            $r.ExitCode | Should -Be 0
            $r.Calls | Should -BeNullOrEmpty
            $r.Output | Should -Match $Text
            $r.Output | Should -Match '1 with nothing to suspend, 0 failed'
        }
    }

    Context 'failures' {
        It 'fails when one of several drives fails' {
            $global:T.Drives += New-Drive 'D:'
            $global:T.FailOn = 'D:'
            $r = Invoke-Script @{ RebootCount = 1; AllDrives = $true }
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'C: suspended'
            $r.Output | Should -Match 'D: FAILED: Access is denied'
        }
        It 'fails when the drive is still protected afterwards' {
            $global:T.Ignore = 'C:'
            $r = Invoke-Script @{ RebootCount = 1 }
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'protection is still on'
        }
        It 'fails on a locked drive with -AllDrives' {
            $global:T.Drives += New-Drive 'D:' 'Data' 'Unknown' 'FullyEncrypted' 'Locked'
            (Invoke-Script @{ RebootCount = 1; AllDrives = $true }).ExitCode | Should -Be 1
        }
        It 'shows why when BitLocker is missing' {
            $global:T.NoBitLocker = $true
            $r = Invoke-Script @{ RebootCount = 1 }
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'BitLocker is not installed'
        }
    }

    Context 'remote machines' {
        It 'suspends a remote machine' {
            $r = Invoke-Script @{ ComputerName = $script:Remote }
            $r.ExitCode | Should -Be 0
            $r.Calls | Should -Be 'C:/1'
            $global:T.Remote | Should -Contain $script:Remote
        }
        It 'treats localhost as this machine' {
            (Invoke-Script @{ ComputerName = 'localhost' }).ExitCode | Should -Be 0
            $global:T.Remote | Should -BeNullOrEmpty
        }
        It 'shows why when <Setting> is set' -TestCases @(
            @{ Setting = 'NoPing'; Text = 'No answer to a ping' }
            @{ Setting = 'NoWinRM'; Text = 'WinRM is not available: Connection refused' }
        ) {
            $global:T[$Setting] = $true
            $r = Invoke-Script @{ ComputerName = $script:Remote }
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match $Text
            $r.Calls | Should -BeNullOrEmpty
        }
        It 'keeps going after a machine fails' {
            $r = Invoke-Script @{ ComputerList = 'no-such-host.invalid', $script:Remote }
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match '1 suspended, 0 with nothing to suspend, 1 failed'
        }
    }

    Context 'list files' {
        It 'reads names from a file, skipping blank lines and repeats' {
            Set-Content TestDrive:\list.txt $script:Remote, '', " $script:Remote ", 'localhost'
            $r = Invoke-Script @{ ComputerList = (Join-Path $TestDrive 'list.txt') }
            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match 'Machines: 2'
        }
        It 'stops when the file does not exist' {
            $r = Invoke-Script @{ ComputerList = 'C:\missing\list.txt' }
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'List file not found'
        }
        It 'stops when the file is empty' {
            Set-Content TestDrive:\empty.txt ''
            $r = Invoke-Script @{ ComputerList = (Join-Path $TestDrive 'empty.txt') }
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'no computer names'
        }
    }

    Context 'other options' {
        It 'changes nothing with -WhatIf' {
            $r = Invoke-Script @{ RebootCount = 1; WhatIf = $true }
            $r.ExitCode | Should -Be 0
            $r.Calls | Should -BeNullOrEmpty
            $r.Output | Should -Match 'Nothing was changed'
        }
        It 'shows the help without options' {
            $r = Invoke-Script @{}
            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match 'USAGE'
            $r.Calls | Should -BeNullOrEmpty
        }
        It 'writes a log' {
            $null = Invoke-Script @{ RebootCount = 1; EnableLogging = $true; LogPath = $TestDrive }
            Get-Content (Join-Path $TestDrive 'SuspendBitlocker_*.log') -Raw | Should -Match 'C: suspended for 1 reboot'
        }
        It 'stops when the log folder does not exist' {
            $r = Invoke-Script @{ RebootCount = 1; EnableLogging = $true; LogPath = (Join-Path $TestDrive 'nope') }
            $r.ExitCode | Should -Be 1
            $r.Calls | Should -BeNullOrEmpty
        }
    }
}
