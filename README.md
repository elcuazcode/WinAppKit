# WinAppKit

Graphical installer for a standard toolset on a new Windows computer. A technician runs one command, then either checks individual apps and clicks **Install Selected Apps** (blue), or clicks **Install Mgmt Standard Tools** (orange) to install the whole standard set.

Based on [ChrisTitusTech/winutil](https://github.com/ChrisTitusTech/winutil) (MIT), reduced to app installation and a system information view. All tweaks, debloat, Windows Update and ISO features were removed.

## Run

Open **PowerShell as Administrator** and run:

```powershell
irm https://raw.githubusercontent.com/elcuazcode/WinAppKit/main/WinAppKit.ps1 | iex
```

If PowerShell is not elevated, the script asks for elevation (UAC) and relaunches itself.

## Features

| Tab | What it does |
|---|---|
| Install Apps | Catalog grouped by category. **Install Selected Apps** installs only what is checked. **Install Mgmt Standard Tools** installs every app marked STANDARD and ignores the checkboxes. Search, live log and progress. |
| System Info | Device, Windows, hardware, network, TPM / Secure Boot / BitLocker, virtualization (WSL2) and package managers. Copy to clipboard or export to TXT/CSV. |

Install order: package managers → winget apps → Chocolatey-only apps → WSL (last, because it requires a restart). A failed winget install is retried with Chocolatey when possible. At the end a summary is shown and, if needed, a restart is offered.

**Restart the computer after running the script.** It is recommended after every run. On a computer without WSL it is required: the distributions show `Pending restart`, so after restarting run the script again, check them and click **Install Selected Apps**.

Logs: `C:\ProgramData\WinAppKit\logs\` (one `.log` and one `.csv` per run).

The interface and the log are in English on any Windows language. Lines starting with `wsl:` are copied from Windows and keep its language.

## Repository layout

```
Compile.ps1              Builds WinAppKit.ps1 (the file irm downloads)
WinAppKit.ps1            Generated. Commit it after every change.
config/applications.json App catalog (winget / choco IDs, category, description)
config/presets.json      Standard preset (its "content" is the name on the buttons)
functions/               One function per file
scripts/start.ps1        Elevation, STA check, shared state
scripts/main.ps1         Window, events, cleanup
xaml/MainWindow.xaml     User interface
```

## Add or change an app

1. Find the ID: `winget search <name>` (or `choco search <name>` if it is not in winget).
2. Add an entry to `config/applications.json`:

   ```json
   "keepassxc": {
       "category": "Utilities",
       "content": "KeePassXC",
       "description": "Offline password manager.",
       "link": "https://keepassxc.org/",
       "winget": "KeePassXCTeam.KeePassXC",
       "choco": "keepassxc"
   }
   ```

   Use `"winget": "na"` for Chocolatey-only apps.
3. To include it in the one-click install, add its key to `config/presets.json`.
4. Run `.\Compile.ps1`, test with `.\WinAppKit.ps1`, then commit and push both the sources and `WinAppKit.ps1`.

## Build

```powershell
.\Compile.ps1 -GitHubUser <GitHubUser>          # build
.\Compile.ps1 -GitHubUser <GitHubUser> -Run     # build and launch
```

`-GitHubUser` sets the URL the script uses to relaunch itself elevated.
