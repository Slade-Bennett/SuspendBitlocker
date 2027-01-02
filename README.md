<p align="center">
  <img src="assets/banner.png" alt="SuspendBitlocker: pauses BitLocker for updates, on one PC or many" width="100%">
</p>

<p align="center">
  <img src="https://img.shields.io/badge/PowerShell-4.0%2B-47319a?labelColor=2b3034" alt="Requires PowerShell 4.0 or later">
  <img src="https://img.shields.io/badge/runs-locally%20or%20remotely-47319a?labelColor=2b3034" alt="Runs locally or remotely">
  <a href="https://github.com/Slade-Bennett/SuspendBitlocker/actions/workflows/tests.yml"><img src="https://img.shields.io/github/actions/workflow/status/Slade-Bennett/SuspendBitlocker/tests.yml?branch=main&label=tests&labelColor=2b3034" alt="Tests status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/Slade-Bennett/SuspendBitlocker?labelColor=2b3034&color=47319a" alt="License"></a>
</p>

SuspendBitlocker pauses BitLocker on one or more Windows machines for a set number of reboots. Use it before a BIOS, firmware or hardware change, so the machine doesn't stop at the recovery key screen when it restarts.

> [!WARNING]
> Your data stays encrypted while BitLocker is suspended, but the key is stored unprotected on the drive. Anyone who has the drive can read it. Use the lowest reboot count that covers the work.

## Quick start

1. [**Download the ZIP**](https://github.com/Slade-Bennett/SuspendBitlocker/archive/refs/heads/main.zip) and extract it, or clone the repository.

2. Open PowerShell **as administrator** in that folder, then allow the script to run. The first line only affects the open window. The second is for files that came from the ZIP:

   ```powershell
   Set-ExecutionPolicy -Scope Process RemoteSigned
   Unblock-File .\SuspendBitlocker.ps1
   ```

3. Suspend BitLocker on this machine for one reboot:

   ```powershell
   .\SuspendBitlocker.ps1 -RebootCount 1
   ```

4. [Check the result](#checking-the-result) before you start the work.

Running the script with no options shows the help and changes nothing.

## Requirements

| Where | What you need |
|---|---|
| **Your machine** | Windows with PowerShell 4.0 or later, run as administrator |
| **Remote machines** | WinRM turned on, ping allowed through the firewall, and an account that is an administrator there |
| **Every target** | Windows 8 or Windows Server 2012 or later, with the BitLocker PowerShell commands available |

The script connects as the account you are signed in with. Use computer names instead of IP addresses.

## Usage

```powershell
.\SuspendBitlocker.ps1 -RebootCount 2                               # this machine
.\SuspendBitlocker.ps1 -ComputerName PC01                           # one remote machine
.\SuspendBitlocker.ps1 -ComputerList PC01,PC02,PC03 -RebootCount 2  # several machines
.\SuspendBitlocker.ps1 -ComputerList C:\IT\computers.txt -WhatIf    # a list in a file, changing nothing
```

| Option | What it does | Default |
|---|---|---|
| `-ComputerName <name>` | The machine to suspend BitLocker on | This machine |
| `-ComputerList <names or file>` | Several names, or the path to a text file | |
| `-RebootCount <1-15>` | Reboots before protection comes back | `1` |
| `-AllDrives` | Also suspends drives other than the Windows drive | Off |
| `-WhatIf` | Checks each machine and shows what it would suspend, without changing anything | Off |
| `-DelaySeconds <0-86400>` | Waits before it starts, up to 24 hours. Press Ctrl+C to cancel | `0` |
| `-EnableLogging` | Writes a [log file](#logging) | Off |
| `-LogPath <folder>` | Where the log goes. The folder has to exist | Documents |
| `-Help` | Shows the help | |

A list file has one name per line. Empty lines and repeated names are skipped:

```text
PC01
PC02
SRV01
```

## What it does

For each machine, one at a time:

| Step | What happens |
|---|---|
| **Look up** | Resolves the name |
| **Connect** | Pings the machine and tests WinRM. Skipped for this machine |
| **Check BitLocker** | Makes sure the BitLocker commands work |
| **Check for a pending reboot** | Shows a warning if Windows is already waiting to restart, then continues |
| **Suspend** | Suspends the Windows drive, then confirms that protection is off |

If a check fails, or any drive can't be suspended, the machine is counted as failed and the script moves on to the next one. A machine with nothing to suspend is not a failure. The script never restarts a machine.

> [!IMPORTANT]
> The reboot count only works for the Windows drive. Drives that you suspend with `-AllDrives` stay that way until you [resume them yourself](#turning-protection-back-on).

A pending reboot uses up one of your reboots, so restart the machine first or add one to the count.

## Checking the result

The script confirms each drive it suspends. To look for yourself:

```powershell
Get-BitLockerVolume | Select-Object MountPoint, VolumeType, ProtectionStatus
```

For a remote machine:

```powershell
Invoke-Command -ComputerName PC01 { Get-BitLockerVolume } | Select-Object MountPoint, VolumeType, ProtectionStatus
```

A suspended drive shows `Off`. So does a drive that never used BitLocker.

## Turning protection back on

The Windows drive turns protection back on by itself after the last reboot. To do it sooner, or for a drive that you suspended with `-AllDrives`, run this for each one:

```powershell
Resume-BitLocker -MountPoint "C:"
```

## Logging

Use `-EnableLogging` to keep a record of each machine, each drive and every error:

```powershell
.\SuspendBitlocker.ps1 -ComputerList C:\IT\computers.txt -EnableLogging -LogPath C:\Logs
```

Each run creates its own file, named `SuspendBitlocker_<date>_<time>.log`.

## Exit codes

| Code | Meaning |
|---|---|
| `0` | Every machine is suspended, or had nothing to suspend |
| `1` | At least one machine failed, or the script could not start |

## Troubleshooting

The reason is shown under the machine that failed.

<details>
<summary><b>Invalid hostname</b></summary>

<br>

The name could not be found in DNS.

</details>

<details>
<summary><b>No network connectivity</b></summary>

<br>

The machine is off, or its firewall blocks ping. The script needs an answer to a ping even if WinRM works.

</details>

<details>
<summary><b>Remote connection unavailable</b></summary>

<br>

Run this on the remote machine as administrator:

```powershell
Enable-PSRemoting -Force
```

</details>

<details>
<summary><b>BitLocker not available</b></summary>

<br>

The BitLocker commands are missing, or your account isn't an administrator on that machine. On Windows Server, the BitLocker feature has to be installed first.

</details>

<details>
<summary><b>Could not suspend BitLocker</b></summary>

<br>

Windows refused to suspend a drive, or protection was still on afterwards. With `-AllDrives`, this also happens when a drive is locked. Unlock it first, or leave out `-AllDrives`.

</details>

## Development

The tests use stand-ins for the BitLocker commands and the remote machines, so they change nothing on your machine. Run them on Windows, as administrator, with [Pester 5](https://pester.dev):

```powershell
Invoke-Pester .\tests
```

GitHub Actions runs them on every push, in Windows PowerShell 5.1 and PowerShell 7.

## License

[MIT](LICENSE)
