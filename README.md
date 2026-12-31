<p align="center">
  <img src="assets/banner.png" alt="SuspendBitlocker: pauses BitLocker for updates, on one PC or many" width="100%">
</p>

<p align="center">
  <img src="https://img.shields.io/badge/PowerShell-4.0%2B-47319a?labelColor=2b3034" alt="Requires PowerShell 4.0 or later">
  <img src="https://img.shields.io/badge/runs-locally%20or%20remotely-47319a?labelColor=2b3034" alt="Runs locally or remotely">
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
.\SuspendBitlocker.ps1 -ComputerList C:\IT\computers.txt            # a list in a file
```

| Option | What it does | Default |
|---|---|---|
| `-ComputerName <name>` | The machine to suspend BitLocker on | This machine |
| `-ComputerList <names or file>` | Several names, or the path to a text file | |
| `-RebootCount <1-15>` | Reboots before protection comes back | `1` |
| `-DelaySeconds <0-86400>` | Waits before it starts, up to 24 hours. Press Ctrl+C to cancel | `0` |
| `-EnableLogging` | Writes a [log file](#logging) | Off |
| `-LogPath <folder>` | Where the log goes. The folder has to exist | Documents |
| `-Help` | Shows the help | |

A list file has one name per line. Empty lines are skipped:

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
| **Suspend** | Suspends every drive that has protection turned on |

If a check fails, the machine is counted as failed and the script moves on to the next one. It never restarts a machine.

> [!IMPORTANT]
> The reboot count only applies to the Windows drive. Other BitLocker drives are suspended too, but they may stay that way until you [resume them yourself](#turning-protection-back-on).

A pending reboot uses up one of your reboots, so restart the machine first or add one to the count.

## Checking the result

A machine with several drives can be reported as a success even if one of them failed, so check the drives themselves:

```powershell
Get-BitLockerVolume | Select-Object MountPoint, VolumeType, ProtectionStatus
```

For a remote machine:

```powershell
Invoke-Command -ComputerName PC01 { Get-BitLockerVolume } | Select-Object MountPoint, VolumeType, ProtectionStatus
```

A suspended drive shows `Off`. So does a drive that never used BitLocker.

## Turning protection back on

The Windows drive turns protection back on by itself after the last reboot. To do it sooner, or for any other drive, run this for each one:

```powershell
Resume-BitLocker -MountPoint "C:"
```

## Logging

Without `-EnableLogging`, the script only shows short messages and doesn't save anything. Turn it on to keep a record, or to see why a machine failed:

```powershell
.\SuspendBitlocker.ps1 -ComputerList C:\IT\computers.txt -EnableLogging -LogPath C:\Logs
```

Each run creates its own file, named `SuspendBitlocker_<date>_<time>.log`.

## Exit codes

| Code | Meaning |
|---|---|
| `0` | No machine was reported as failed |
| `1` | At least one machine failed, or the script could not start |

## Troubleshooting

Run it again with `-EnableLogging` first. The log has the full error message, which the screen leaves out.

<details>
<summary><b>Invalid hostname</b></summary>

<br>

The name could not be found in DNS. If you used a list file, check its path too. A path that doesn't exist is treated as a computer name.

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

This also appears when there was nothing to suspend, because no drive uses BitLocker or all of them are suspended already. [Check the drives](#checking-the-result) to find out which it is.

</details>

## License

[MIT](LICENSE)
