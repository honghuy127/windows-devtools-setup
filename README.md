# Windows DevTools Setup

[![CI](https://github.com/honghuy127/windows-devtools-setup/actions/workflows/ci.yml/badge.svg)](https://github.com/honghuy127/windows-devtools-setup/actions/workflows/ci.yml)

Set up a Windows workstation for software development, document processing and AI coding agents in one go. Choose what you need in a checkbox window, and let the installer handle the rest.

If several people or agents use the same machine, they can share Python, development tools, browser downloads and model caches. Each account keeps its own projects, sign-ins and app settings.

[Get started](#get-started) · [Update tools](#install-a-missing-tool-or-update-your-setup) · [Uninstall](#uninstall-tools) · [Troubleshooting](#troubleshooting)

[Installation](docs/installation.md) · [Configuration](docs/configuration.md) · [Health report](docs/troubleshooting.md) · [Migration](docs/migration.md) · [Removal](docs/uninstall.md) · [Recovery](docs/recovery.md) · [Architecture](docs/architecture.md) · [Testing](docs/testing.md)

## Get started

You need Windows 10 or 11, an administrator account, [WinGet](https://learn.microsoft.com/windows/package-manager/winget/) (included with App Installer), and internet access for downloads. The kit supports x64 and ARM64, provided the selected packages have compatible installers.

1. [Download the ZIP](https://github.com/honghuy127/windows-devtools-setup/archive/refs/heads/main.zip). In File Explorer, open its Properties and select **Unblock** if shown, then extract it. If you already have Git, run `git clone https://github.com/honghuy127/windows-devtools-setup.git` instead.
2. Open PowerShell as administrator and navigate to the extracted or cloned folder.
3. Run the following commands.

```powershell
Set-ExecutionPolicy -Scope Process Bypass -Force
.\Install-DevTools.ps1
```

The first command allows the setup scripts to run in this PowerShell session. The second opens the installer.

Select the tool families you want and click **Install selected**. All optional families are preselected except Visual Studio C++ Build Tools, which require a much larger download.

When setup finishes, review any warnings. Sign out and back in so the updated PATH and environment variables take effect. Each user can then sign in to their own AI apps.

> If Smart App Control is enabled, the installer stops before making changes because the managed Python build is unsigned. Its message explains where to find the setting in Windows Security.

## What can I install?

The shared foundation, including uv and Python 3.13, is maintained on every installation run. Everything else is selectable.

| Tool family | What you get |
| --- | --- |
| Development | Git, GitHub CLI, Node.js LTS, VS Code, FFmpeg, CMake, Ninja, ripgrep, jq |
| Documents | LibreOffice, Pandoc, Tesseract OCR with English, Vietnamese, Japanese and simplified/traditional Chinese data, including vertical Japanese and Chinese |
| AgentEnv | A shared Python environment with Office and PDF libraries, Python OCR support, web scraping, Playwright with Chromium, pandas, NumPy and plotting tools |
| AgentInstructions | Shared environment instructions for Claude Code, Codex and Antigravity |
| Claude | Claude desktop, including Cowork |
| Codex | Codex desktop |
| AntigravityCLI | Google Antigravity CLI, available as `agy` |
| AntigravityApp | Google Antigravity standalone desktop app |
| BuildTools | Visual Studio C++ Build Tools |

The names in the first column also work with the `-Components` command-line option. For OCR and document conversions from Python, select Documents along with AgentEnv.

Shared tools and the Python environment live in `C:\DevTools` or their machine-wide Windows installation locations. Claude and Codex desktop are provisioned for all accounts. The AgentInstructions family also supports existing Claude Code and Codex CLI installations. Antigravity App has a per-user installer, so the kit downloads it once and installs it in each user's session. The signed-in console user gets an immediate installation attempt, and other accounts get one at sign-in.

## Use your tools

Once the selected families are installed, open a regular terminal. If you selected **AgentEnv**, the default `python` already has the Python packages used for everyday automation.

```powershell
python --version
python -c "import pandas, docx, pypdf; print('Ready')"
```

Use **uv** for project-specific dependencies. Start with these commands in a new project folder.

```powershell
uv init
uv add requests
uv run python main.py
```

For a one-off script that needs an extra library, use `uv run --with package script.py` and include every dependency the script needs. To explicitly use the shared preconfigured environment from within a project, run `agent-python script.py`.

The shared Python environment is read-only for regular users. This keeps one account or agent from accidentally changing packages that other people rely on.

To open Antigravity, search for **Antigravity (DevTools)** in Start. The shortcut installs the app if necessary, then opens it. For terminal work, run `agy`. Claude and Codex are available from Start.

### Check that everything works

Run this in a non-elevated PowerShell after signing in again.

```powershell
C:\DevTools\setup\Test-DevTools.ps1
```

The test checks the installation for your account. It includes PATH, the shared environment, installed tools and desktop app registration. With AgentEnv installed, it also tests Office and PDF creation, web parsing and Chromium. Document conversion and OCR are tested when the Documents family is installed.

Run the test in each account that needs the tools, including agent terminals if you want to check their access to the shared environment.

## Install a missing tool or update your setup

Run `Install-DevTools.ps1` again and select the families you want. Each run checks the latest stable uv release and the latest versions available from WinGet, including Claude, Codex and Antigravity. Packages already at the latest version or newer are skipped. Python stays on the supported 3.13 series and receives the latest compatible patch available through uv. The shared agent environment uses its dependency lockfile. Verified installers and browser caches are reused when current.

If a version check fails, review the warning and retry when the download service is available. Antigravity's desktop app updates in each user's session when the app is closed. A cleared checkbox skips that family for this run. If it was installed before, it stays installed.

To install or repair the Antigravity desktop app, alongside the shared foundation, run this command.

```powershell
.\Install-DevTools.ps1 -Components AntigravityApp
```

Run installation commands in an administrator PowerShell that permits scripts.

### Command-line options

| Option | Purpose |
| --- | --- |
| `-NonInteractive` | Install the default selection without opening the window |
| `-Components Documents,AntigravityCLI` | Install only the named optional families |
| `-Interactive -Components AntigravityApp` | Open the window with the named family preselected |
| `-InstallBuildTools` | Include the Visual Studio C++ Build Tools |
| `-SkipExtras` | Skip Development, Documents and Antigravity CLI |
| `-SkipAgentEnv`, `-SkipAgentInstructions`, `-SkipDesktopApps` | Skip the corresponding parts |
| `-SharedRepoRoots D:\Projects` | Add trusted shared repository roots to Git's system `safe.directory` configuration |
| `-GitAutoCrlf input` | Set Git's system line-ending policy (`true`, `false` or `input`) |
| `-NoDeveloperMode` | Skip enabling Windows Developer Mode |

When the window opens, selection options initialize its checkboxes. For automation, use `-NonInteractive` or an explicit `-Components` list.

### Automation and verification

When launching the main scripts with PowerShell's `-File` option, check the exit code before continuing.

| Exit | Meaning |
|---|---|
| 0 | Maintenance finished. Sign-in and per-user verification may still be needed. |
| 1 | Terminating error. Check the error and the last operation report. |
| 2 | Optional WinGet or desktop provisioning was incomplete. Retry the affected families. |
| 3 | Another selection was interrupted, or removal requires a retry. Review the operation report. |
| 3010 | The installer verified the selected software and a WinGet installation requested a restart. |

The version 3 marker records verified WinGet families, failed families and package ownership. Successful setup cancels pending user removals for that family.

#### Recovering interrupted maintenance

The main installer and uninstaller keep the current and previous reports in `C:\DevTools\.operation.json` and `.operation.previous.json`. A new installation starts recording after the initial root and marker exist. The maintenance scripts share a machine-wide lock.

```powershell
Get-Content -LiteralPath C:\DevTools\.operation.json -Raw -Encoding UTF8 | ConvertFrom-Json
```

For `Running` with no active installer, or `RecoveryRequired`, correct the reported problem and rerun the **same main command with the same selection and settings**. Setup rechecks installed versions. Removal skips completed families and reuses its per-user operation ID. Different requests exit with code 3. If abandoning an interrupted plan, inspect the machine, then archive the current report under a different name while no maintenance is running. This allows another plan to start and does not undo completed work.

If a tracked setting write fails, the kit attempts to reverse that write when the current value matches what it applied. Successful independent changes remain in place. Third-party installers, partially applied external commands and power loss may require manual repair. The lower-level scripts share the lock but do not resume a main operation on their own.

`Test-DevTools.ps1` skips the symlink probe when Developer Mode was not requested, writable-cache checks for accounts outside a restricted group, and browser launch when Chromium is managed separately. Build Tools verification compiles and links a small program using the Windows SDK. If a current Build Tools installation lacks the C++ workload, add it through Visual Studio Installer and retry setup.

### Sharing caches on a multi-user machine

The default setup shares package, browser and model caches across authenticated accounts in `C:\DevTools\cache` and `C:\DevTools\models`. This avoids downloading the same large files for each user.

Desktop app data remains per account. Claude Cowork, for example, creates its own VM disk under each user's `%LOCALAPPDATA%\Claude-Data` when enabled. Include that in your disk-space planning if multiple users use Cowork.

To give a smaller group write access, run the installer with these options.

```powershell
.\Install-DevTools.ps1 -Writers Members -WriterMembers alice,bob
```

The default group is `DevTools Writers`. Set `-WritersGroup` to use a different name when configuring the machine. The default mode `-Writers AllUsers` allows every authenticated account to write to the shared caches, so use it on machines where the accounts trust each other.

If you prefer individual caches, use `-PrivateCaches` on the first install. Python and installed software are still shared. With AgentEnv installed, each user can provision Chromium in their own browser cache using the following command.

```powershell
agent-python -m playwright install chromium
```

Setup reuses the existing cache mode and writers group on reruns. Choose the mode during the first installation because changing between shared and private caches requires a separate migration.

## Uninstall tools

Close the selected apps, open the repository folder in an administrator PowerShell and run the uninstaller.

```powershell
.\Uninstall-DevTools.ps1
```

**Codex CLI** and **Claude Code CLI** are separate from the desktop apps. Select each CLI explicitly or preview both with `.\Uninstall-DevTools.ps1 -Components CodexCLI,ClaudeCLI -WhatIf`. These options apply only to the Windows account running the uninstaller and keep personal settings. See [supported installations](docs/uninstall.md#command-line-tools).

The uninstall window begins with all boxes unchecked. Select **Remove** for the families you want to uninstall. Select **Remove settings** for the families whose personal settings you also want to delete.

If you want to preview changes before removing anything, use `-WhatIf`.

```powershell
# Preview the removal of both Antigravity clients
.\Uninstall-DevTools.ps1 -Components AntigravityApp,AntigravityCLI -WhatIf

# Keep settings for both clients
.\Uninstall-DevTools.ps1 -Components AntigravityApp,AntigravityCLI

# Remove CLI settings as well, while keeping desktop settings
.\Uninstall-DevTools.ps1 -Components AntigravityApp,AntigravityCLI -SettingsFor AntigravityCLI
```

Use `-RemoveSettings` to request settings cleanup for all selected families that offer it. `-SettingsFor` lets you choose individual families. For unattended operations, provide `-Components` explicitly.

The uninstaller removes machine-wide tools and stops desktop provisioning. It then attempts user-level app removal and settings cleanup in the signed-in console session. Other existing accounts finish when they sign in. Sign out and back in to refresh PATH after removal.

The shared core is also selectable as `SharedCore` in the uninstall tool. Select `AgentEnv` as well if the shared Python environment is still installed, since it depends on the core. Project files, shared caches and downloaded models are retained. Project virtual environments that depend on the removed interpreter may need to be recreated. The setup kit stays available for reinstalling or removing other families later.

### Package ownership

Use `-DeferUserRemoval` on unattended machines to queue per-user cleanup for sign-in without launching an immediate task in the console session. Machine removal still runs immediately.

For Development, Documents, AntigravityCLI and BuildTools, removal defaults to explicitly adopted packages and machine WinGet packages that the kit observed as absent before a successful, verified installation. Older installations lack ownership records. Their packages and packages with uncertain ownership are preserved by default. `-RemovePreExistingPackages` explicitly includes every catalog package in the selected WinGet families. This switch has no effect on desktop app removal or explicit settings cleanup.

### Migrating an existing machine

Run the inventory command from this checkout or an updated setup kit. It queries machine WinGet packages for the four families above. An unverified result preserves any existing ownership record.

```powershell
.\Get-DevToolsInventory.ps1
.\Get-DevToolsInventory.ps1 -Format Json
```

Use an administrator session to preview reconciliation. Without `-WhatIf`, reconciliation removes records for confirmed missing packages. To take responsibility for an existing package, include its exact catalog ID in `-AdoptPackages`. An adopted package becomes eligible for future removal.

```powershell
.\Update-DevToolsInventory.ps1 -WhatIf
.\Update-DevToolsInventory.ps1 -AdoptPackages Git.Git,Ninja-build.Ninja -WhatIf
```

The first migration saves `.devtools-managed.before-v3`. Inventory updates also save the preceding marker as `.devtools-managed.before-inventory`. These files contain metadata. Restoring one does not reinstall software. Review unknown ownership individually, particularly after an interruption between a vendor installation and its verification.

### Restoring machine settings

`C:\DevTools\.settings.json` records original and applied values. Removal preserves subsequent administrator edits when the current value differs from the recorded one. Earlier values from before journaling cannot be recovered.

- Development removal restores tracked VS Code policy, Git system values and only the shared repository entries added by the kit.
- Document-tool PATH additions and dedicated Python PATH changes are tracked separately. The kit records the original positions of dedicated entries.
- SharedCore settings cleanup restores tracked Python and cache settings and writer membership. Only an empty, kit-created group with the original SID can be removed. Shared caches and models remain on disk.
- Long paths and Developer Mode are restored during SharedCore settings cleanup when no managed WinGet families remain. If cleanup is deferred, repeat it after those families are removed.

### Keep or remove settings

Settings are kept by default. Windows can delete the Claude or Codex MSIX data container during uninstall, so the tool first backs up file-based app data (LocalState, RoamingState and LocalCache) when settings are retained. It also backs up Antigravity's roaming app data in this mode before running its uninstaller.

Backups are stored in each user's profile at the following location.

```text
%LOCALAPPDATA%\DevTools\UninstallBackups\<family>\<operation-id>
```

After reinstalling an app, close it before manually restoring the saved files. Claude and Codex backups contain the package family name and the corresponding `LocalState`, `RoamingState` and `LocalCache` directories under it. Their installed locations are under `%LOCALAPPDATA%\Packages\<package-family>`. The Antigravity `Roaming-Antigravity` backup corresponds to `%APPDATA%\Antigravity`.

If a backup fails, the affected app removal is deferred for another attempt. Choosing **Remove settings** for an MSIX app allows Windows to remove its data container, including local app state.

For other selected settings, the cleanup is limited to known configuration files.

| Family | Settings cleanup |
| --- | --- |
| Development | Git config, `.npmrc`, GitHub CLI config, VS Code preferences and keybindings |
| Documents | LibreOffice `registrymodifications.xcu`, Pandoc `defaults.yaml` / `defaults.yml` |
| Claude | MSIX app data and roaming Claude config/settings and desktop configuration JSON files |
| Codex | MSIX app data and roaming Codex config/settings JSON files |
| AntigravityCLI | `.gemini/antigravity-cli/settings.json` and `keybindings.json` |
| AntigravityApp | Roaming Antigravity `config.json`, `settings.json` and `Preferences` |
| SharedCore | uv configuration and matching DevTools machine environment settings |

The tool removes the managed instruction block when you choose AgentInstructions. Personal text in those instruction files is kept. It also removes the PATH entries for the shared Python tools when you remove their environment.

## Read-only inventory

Run `.\Get-DevToolsInventory.ps1 -Scope Health` in a standard shell to check the local installation without starting WinGet or executing installed packages. Add `-IncludeCacheSize` for a potentially slow scan of shared cache and model folders. The default scope remains `Packages` for compatibility. `All` combines the health snapshot with WinGet results.

```powershell
.\Get-DevToolsInventory.ps1 -Scope Health -Format Object |
    Where-Object Status -in 'Missing','MachineDrift','SessionDrift','Incomplete','Pending','Unreadable'
.\Get-DevToolsInventory.ps1 -Scope All -Format Json |
    Set-Content -LiteralPath .\devtools-inventory.json -Encoding UTF8
```

See [report interpretation](docs/troubleshooting.md) before sharing a report or taking corrective action.

## Troubleshooting

**Antigravity does not appear in Start.** Sign out and back in, or try the shared **Antigravity (DevTools)** shortcut. To retry installation manually, run `C:\DevTools\setup\Install-AntigravityApp.ps1` in the affected user's non-elevated PowerShell. Its log is at `%LOCALAPPDATA%\DevTools\Antigravity-install.log`.

**Codex says `cua_repl` or `node_repl` is missing.** These runtimes come with Codex desktop. App updates can leave older runtime paths in its generated configuration. Fully quit the desktop app, then run the following in a regular PowerShell in the affected account.

```powershell
C:\DevTools\setup\Test-CodexComputerUse.ps1 -Repair
```

The check opens the current registered desktop app if it finds stale paths, allowing the app to refresh its configuration. The installer also runs this check for the signed-in user after Codex provisioning. If Computer Use requires initial setup, enable the appropriate access in the app's Computer Use settings. Start a new local task and select `@Computer` or `@Browser` to verify access. See [Computer Use setup](https://learn.chatgpt.com/docs/computer-use) and [browser extension setup](https://learn.chatgpt.com/docs/chrome-extension).

**An app did not uninstall.** Close it and sign in again, or run `C:\DevTools\setup\Uninstall-UserTools.ps1` without administrator privileges in the affected account. See `%LOCALAPPDATA%\DevTools\uninstall.log` for errors. Reinstalling a tool through the setup kit cancels pending removals for that family.

**Python or a command resolves to an old location.** Sign out and back in, restart your terminal or agent, and run `Test-DevTools.ps1`. If you intentionally want bare Python as the default while keeping AgentEnv, run `C:\DevTools\setup\Install-AgentEnv.ps1 -NoDefault` as administrator.

**An agent has not picked up the shared instructions.** Claude Code has a machine-wide managed file. Codex uses instructions in each existing `.codex` profile, and Antigravity uses each existing profile's `.gemini/GEMINI.md`. Run `C:\DevTools\setup\Install-AgentInstructions.ps1` as administrator for new profiles, or pass `-Users alice,bob`. Restart the agent afterwards.

## Maintainer notes

The main entry points are `Install-DevTools.ps1`, `Uninstall-DevTools.ps1` and `Test-DevTools.ps1`. The installer copies the kit into `C:\DevTools\setup` and keeps track of the installed families so later runs can update or remove individual components.

| File | What to change |
| --- | --- |
| [DevTools-Catalog.ps1](DevTools-Catalog.ps1) | WinGet package IDs and tool families |
| [Setup-DevTools.ps1](Setup-DevTools.ps1) | Latest uv release, supported Python series and verified Tesseract language data |
| [Install-DesktopApps.ps1](Install-DesktopApps.ps1) | Desktop app provisioning and verified installer caching using the latest WinGet versions |
| [Test-CodexComputerUse.ps1](Test-CodexComputerUse.ps1) | Per-account Codex runtime diagnosis and refresh |
| [agent-env/pyproject.toml](agent-env/pyproject.toml) | Shared Python dependencies |
| [agent-instructions.md](agent-instructions.md) | Instructions delivered to the coding agents |

After editing Python dependencies in the repository, regenerate the lockfile and commit both files.

```powershell
uv lock --project agent-env --python 3.13
```

Add `--upgrade` if you intend to update the full dependency set. To deploy a change, pull the repository on each machine and rerun the installer as administrator. This refreshes `C:\DevTools\setup` from the repository, where you should make source changes.

The lower-level scripts are available for targeted administration. `Setup-DevTools.ps1` builds the shared foundation, `Install-AgentEnv.ps1` syncs the venv, `Install-AgentInstructions.ps1` updates managed instruction blocks, and `Install-DesktopApps.ps1` provisions the desktop apps. Its `-Remove` switch only stops future provisioning, so use the main uninstall tool to remove existing users' apps as well.

### Testing the lifecycle

Run these offline checks from a standard PowerShell session with Python and Git on PATH. CI runs the regression, contract and process suites under Windows PowerShell 5.1 and PowerShell 7. The process suite uses separate processes to verify lock contention, interruption, conflict handling and retry. Run it when no DevTools maintenance is active.

```powershell
.\tests\Run-Offline.ps1 -ReportDirectory $env:TEMP\devtools-checks
```

For machine-level testing, use **Actions → Disposable Windows lifecycle → Run workflow** on `main`. This manual workflow uses three fresh GitHub-hosted Windows Server 2025 x64 runners. It downloads real tools and changes machine settings in those disposable VMs. The driver refuses an existing DevTools installation. Do not run the hosted driver on a workstation.

| Profile | Shell | Additional checks |
| --- | --- | --- |
| Private | PowerShell 7 | Private caches, locked agent environment installation and selective removal |
| Restricted | Windows PowerShell 5.1 | Group membership for an explicit writer |
| Shared | PowerShell 7 | Authenticated Users membership and shared cache settings |

Every profile checks a fresh foundation, repeated setup, migration from a simulated version 2 marker, uninstall preview, settings restoration and reinstallation. The workflow retains per-stage reports and a summary for seven days. Inspect the last stage and job log if a run fails. These server tests do not cover desktop sign-in, real multi-user sessions, WinGet application installation, Windows 10/11 client editions or ARM64.

CI checks PowerShell 5.1 and 7 syntax, runs PSScriptAnalyzer, checks the Python lockfile and verifies that the Python scripts compile. Run `Test-DevTools.ps1` on an installed machine for end-to-end checks.

See [Security](SECURITY.md) for the permissions, shared-cache trust model and security reporting information.

## License

[MIT](LICENSE)
