# Windows 资源管理器右键菜单

从 dev-toolchains 根目录执行。先查 Directory、Directory\Background 和 Drive 的 shell 下是否已有 OpenInTerminal、runas 或其他同名菜单。核对 command、显示名和归属，避免重复注册。测试提示 no installed normal verb found 仅表示找不到本脚本的 OpenPwshHere，不能据此判定现有菜单不可用。保留其他工具创建的项。先按[终端外观](operations.md#终端和主机构建)配置普通 pwsh，管理员配置会复制外观。只做检查时仅运行验证命令。

```powershell
pwsh -NoProfile -File ./scripts/Install-OpenPwshHere.ps1 -Mode WindowsTerminal
pwsh -NoProfile -File ./scripts/Test-OpenPwshHere.ps1
# 需要回退时单独执行
# pwsh -NoProfile -File ./scripts/Install-OpenPwshHere.ps1 -Uninstall
```

安装默认隐藏 Windows Terminal 自带菜单。保留该入口时安装加 -KeepWindowsTerminalVerb，验证加 -AllowWindowsTerminalVerb。验证通过后再分别检查普通窗口和 UAC 提权窗口的工作目录、权限和外观。



Register six per-user Explorer shell verbs that open Scoop's `pwsh.exe` in the right-clicked folder, folder background or drive, and make both the normal and the administrator verb use the **same modern Windows Terminal** application. Use the same verb names as any pre-existing machine-wide entries so the per-user copies win in the merged `HKEY_CLASSES_ROOT` view; this repairs broken `HKLM` verbs without elevation and without deleting anything.

## Why The Two Windows Can Differ

Windows 11 22H2+ delegates console applications to a default terminal host according to `HKCU\Console\%%Startup`. A normal verb launched by Explorer (`ShellExecute`) is delegated to Windows Terminal, but a child started through `Start-Process -Verb RunAs` is launched by the AppInfo service and **bypasses that delegation** — it lands in the legacy conhost window. So "normal opens Windows Terminal, admin opens an old console" is expected when the admin verb uses a RunAs helper. Fix it by making both verbs launch `wt.exe` explicitly and letting a Windows Terminal profile with `"elevate": true` do the elevation. See the reference below for the delegation GUIDs and the full diagnosis.

## Exactly Two Menu Entries

Windows Terminal registers a packaged `IExplorerCommand` verb — shown as
「在终端中打开(T)」in the compact Windows 11 menu — through the
`windows.fileExplorerContextMenus` extension in its AppxManifest. It is a
**third** terminal entry, independent of the six registry verbs this skill
writes. Its COM class is `{9F156763-7844-4DC4-B2B1-901F640F5155}`
(`{02DB545A-3E20-46DE-83A5-1329B1E88B6B}` for Windows Terminal Preview).

The installer hides it by adding those CLSIDs as `REG_SZ` values under
`HKCU\Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked`.
That list is honoured per-user and needs no elevation; HKLM has an equivalent
all-users list that overrides it but requires administrator rights. The change
is logged in `backup-*.json` and restored by `-Uninstall`. Restart Explorer
(restart the shell process or sign out and back in) for the compact menu to
refresh — merely reopening an Explorer window may not be enough. Verify with
`Test-OpenPwshHere.ps1`, which asserts exactly two terminal verbs per context
in both HKCU and the merged HKCR view.

## Workflow

1. Inspect before changing anything. Read `HKLM\SOFTWARE\Classes` and `HKCU\Software\Classes` under `Directory\shell`, `Directory\Background\shell` and `Drive\shell`. Resolve the real `pwsh.exe` under `%SCOOP%\apps\pwsh\current\pwsh.exe` (not a shim). Check `wt.exe`, its App Paths registration, `%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json` and the installed Windows Terminal version (`elevate` needs 1.18+).
2. Run `scripts/Install-OpenPwshHere.ps1` from PowerShell 7. `-Mode Auto` (default) uses Windows Terminal when available and falls back to the legacy RunAs helper otherwise. Force a mode with `-Mode WindowsTerminal` or `-Mode Legacy`; override paths with `-PwshPath`, `-WtPath`, `-WtSettingsPath`, `-InstallDir`, labels with `-NormalLabel` / `-AdminLabel`, and the elevated profile name with `-AdminProfileName`. In Windows Terminal mode the script backs up `settings.json`, adds or refreshes the admin profile (matched by a fixed GUID, idempotent), and clones appearance-only properties from the user's `defaultProfile`. It also hides the packaged Windows Terminal verb by default; pass `-KeepWindowsTerminalVerb` to leave that third entry visible.
3. Run `scripts/Test-OpenPwshHere.ps1`. It detects the installed mode from the registry and checks that mode, then asserts the two-entry invariant (exactly `OpenPwshHere` + `OpenPwshHereAdmin` per context in HKCU and HKCR, packaged CLSIDs blocked). Require the printed `RESULT: N passed, 0 failed` line before declaring success. Add `-ProbeWtExe` for a `wt.exe --version` smoke test; add `-AllowWindowsTerminalVerb` only if the installer used `-KeepWindowsTerminalVerb`. Never launch `wt.exe` with a real tab from the verifier: PowerShell waits for packaged apps to exit, which hangs the script.
4. Restart the Explorer shell (or sign out and back in) so the `Blocked` list refreshes the compact menu; reopening a single Explorer window is not enough for this change. On Windows 11 the two surviving legacy verbs appear under 显示更多选项 (Shift+F10), not in the compact first-level menu.
5. Perform the manual acceptance steps that an agent cannot do headlessly: right-click a folder, choose 在终端中打开 and confirm a normal-user Windows Terminal opens in that folder; then choose 在终端中打开（管理员）, accept the UAC prompt and confirm a **Windows Terminal** window (same font/theme) opens elevated in that folder. Check elevation inside it with `([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)`.

## Registered Shape

| Context | Key under `HKCU\Software\Classes` | Placeholder |
| --- | --- | --- |
| Right-click on a folder | `Directory\shell` | `%1` |
| Right-click on empty space inside a folder | `Directory\Background\shell` | `%V` |
| Right-click on a drive | `Drive\shell` | `%1` |

Each context gets two verbs: `OpenPwshHere` (label 在终端中打开) and `OpenPwshHereAdmin` (label 在终端中打开（管理员）, plus `HasLUAShield`). Keep these names fixed; they shadow the broken machine-wide verbs.

Windows Terminal mode (default when available):

- Normal: `"<wt.exe>" -w -1 -d "<placeholder>\."` — uses the user's `defaultProfile`, `-w -1` forces a new window.
- Admin: `"<wt.exe>" -w -1 -p "<AdminProfileName>" -d "<placeholder>\."` — the named profile has `"elevate": true` and `"commandline": "<pwsh.exe>"`.
- The profile is `pwsh (Admin)` with GUID `{b8f1e7c2-3d4a-4f6b-9c5e-1a2b3c4d5e6f}` by default; appearance keys (font, colors, opacity) are cloned from `defaultProfile` so both windows look identical.

Legacy mode (no Windows Terminal):

- Normal: `"<pwsh>" -NoExit -WorkingDirectory "<placeholder>\."`
- Admin: hidden `pwsh.exe -File Launch-AdminPwsh.ps1` → `Start-Process -Verb RunAs`. The helper has a `-DryRun` mode for verification without UAC.

## Essential Constraints

- Append `\.` to every Explorer placeholder, in **both** modes. A raw `"%V"` becomes `"E:\"` at a drive root, where the backslash escapes the closing quote in the Windows command-line parser and corrupts the argument. `E:\.` and `E:\\.` both normalize to `E:\`. Never "simplify" this away; `-d "E:\."` works for Windows Terminal too.
- Use `%1` for selected items and `%V` for folder backgrounds. Do not substitute one for the other.
- Do not rely on the system default-terminal setting. It is per-user, can be "let Windows decide", and never applies to elevated children. Always call `wt.exe` explicitly.
- Do not write to `HKLM\SOFTWARE\Classes` for a repair. It needs elevation, and HKCU already wins in the merged view. Verify the shadow through `Registry::HKEY_CLASSES_ROOT\...`, not only through HKCU.
- `HasLUAShield` is only an icon. In Windows Terminal mode UAC is triggered by the profile's `elevate: true`, and Windows Terminal creates a separate elevated window because elevated and unelevated tabs cannot share a window. Do not try to `Start-Process wt.exe -Verb RunAs` as a substitute — it elevates the whole packaged app and is not the supported path.
- Profile edits must be backed up first and matched by the fixed GUID only so reinstalling is idempotent. Never overwrite the whole `settings.json` with a fixed template, and never remove unrelated profiles. Use `-Uninstall` for rollback.
- Treat a verifier PASS as static + component evidence, not GUI acceptance. It does not click Explorer, does not trigger UAC, and does not prove the elevated Windows Terminal window starts. Report that boundary explicitly.
- Keep exactly two terminal entries. Hide the packaged Windows Terminal verb through the per-user `Blocked` list; never delete the whole `Blocked` key, never remove unrelated CLSIDs or third-party verbs, and assert the two-verb invariant in the verifier. If a machine ignores the HKCU list, an administrator must add the same CLSID value under `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked` manually — that all-users list overrides HKCU. The skill writes HKCU only.
- Never delete the whole `shell` key or unrelated verbs.

# Windows Explorer Shell Verbs For pwsh

Reference detail for the Explorer menu. Load this when diagnosing a failing menu
item, porting the verbs to another account, explaining why a repair uses HKCU,
or explaining why the normal and administrator windows look different.

## 1. Registry Layout And The Merged View

Explorer reads `HKEY_CLASSES_ROOT` (HKCR), which is a merged view of
`HKLM\SOFTWARE\Classes` and `HKCU\Software\Classes`. A per-user subkey with the
same name as a machine-wide subkey wins for that verb. Therefore:

- Keep the verb names `OpenPwshHere` and `OpenPwshHereAdmin` exactly as they
  were in HKLM. Creating a *differently named* verb would leave the broken
  machine-wide entries visible and produce duplicate menu items.
- Verify through `Registry::HKEY_CLASSES_ROOT\...`, not only HKCU. If the merged
  value still shows the old HKLM string, the shadow did not take effect.
- HKCU writes need no elevation. HKLM writes do. On a machine where the broken
  entries are in HKLM and the session is non-elevated, HKCU shadowing is the
  only non-disruptive repair.
- Explorer caches context-menu handlers. Close and reopen Explorer windows
  after installation. Restarting Explorer is a last resort and closes all
  Explorer windows.

Targets and placeholders:

| Registry key (relative to `Classes`) | Trigger | Placeholder | Value |
| --- | --- | --- | --- |
| `Directory\shell` | Right-click on a folder icon | `%1` | selected folder |
| `Directory\Background\shell` | Right-click on empty space inside a folder | `%V` | current folder |
| `Drive\shell` | Right-click on a drive | `%1` | drive root, for example `E:\` |

`%1` and `%V` are substituted by Explorer before `CreateProcess`, not by
`cmd.exe`. Characters such as `&`, `%` and `!` in a path are not re-interpreted
by a shell. Always wrap the placeholder in double quotes.

## 2. Why The Suffix `\.` Is Mandatory

Windows splits a raw command line into argv with these rules: backslashes are
literal unless they immediately precede a double quote; an odd number of
backslashes before a quote escapes that quote into a literal character.

For a drive root, `-WorkingDirectory "%V"` becomes:

```
-WorkingDirectory "E:\"
```

The final `\` escapes the closing quote, so pwsh receives a corrupted argument
(`E:"`) and the terminal opens in the wrong place or fails. Paths containing
spaces are fine with quotes, but drive roots, UNC roots and any path ending in
a backslash are not.

Appending `\.` moves a `.` in front of the closing quote:

```
"E:\."        -> E:\.
"E:\\."       -> E:\\.   (when the placeholder already ended in a backslash)
"C:\a b\."    -> C:\a b\.
```

`Get-Item`/`Directory.SetCurrentDirectory` normalize all of these. Verified on
PowerShell 7.6.9: `E:\.`, `E:\\.`, `E:\sample folder\.` and
`E:\sample folder\\.` all resolve to the intended directory. The same
suffix is used for `wt.exe -d "E:\."`; Windows Terminal accepts the normalized
path.

Do not "fix" this by trimming the trailing backslash: `E:\` trimmed to `E:`
is a drive-relative path meaning the current directory on drive E, which is
wrong.

## 3. Default Terminal Delegation And The Normal/Admin Mismatch

Windows 11 22H2+ can host any console application in Windows Terminal. The
choice lives in `HKCU\Console\%%Startup` (both values are `REG_SZ` GUIDs):

| Setting | `DelegationConsole` | `DelegationTerminal` |
| --- | --- | --- |
| Automatic (Windows Terminal if available) | `{00000000-0000-0000-0000-000000000000}` | `{00000000-0000-0000-0000-000000000000}` |
| Windows Console Host (legacy conhost) | `{B23D10C0-E52E-411E-9D5B-C09FDF709C7D}` | `{B23D10C0-E52E-411E-9D5B-C09FDF709C7D}` |
| Windows Terminal | `{2EACA947-7F5F-4CFA-BA87-8F7FBEEFBE69}` | `{E12CFF52-A866-4C77-9A90-F570A7AA2C6B}` |

Delegation happens inside `ShellExecute` for an ordinary, unelevated console
launch. A process started through `Start-Process -Verb RunAs` is created by
the AppInfo service and **does not go through that delegation**, so it always
gets a legacy conhost window (or the packaged app fails to elevate). That is
why a normal verb can open the modern terminal while the administrator verb
opens an old black console window with a different font. Changing the default
terminal setting cannot fix it: it never reaches the elevated child.

The robust fix is to stop depending on delegation entirely. Both verbs call
`wt.exe` explicitly; the admin verb uses a Windows Terminal profile with
`"elevate": true`, so the elevated window is still the modern terminal. This
also makes the result independent of the per-user default-terminal setting.

## 4. Elevation

`HasLUAShield` only draws the shield icon; it does not elevate anything. Three
mechanisms exist:

- **Windows Terminal profile `"elevate": true`** (preferred, Windows Terminal
  1.18+). The profile's `commandline` is the Scoop `pwsh.exe`. Launching it
  from an unelevated window creates a *new elevated Windows Terminal window*;
  launching it from an already elevated window opens a tab there. Elevated and
  unelevated tabs cannot coexist in one window. The skill's profile is named
  `pwsh (Admin)` with GUID `{b8f1e7c2-3d4a-4f6b-9c5e-1a2b3c4d5e6f}` and is
  matched by GUID only. If the name belongs to another profile, use a different `-AdminProfileName`.
- Name the verb key `runas`. Explorer calls `ShellExecuteEx` with the canonical
  `runas` verb and AppInfo elevates. This cannot be used here because the verb
  name must stay `OpenPwshHereAdmin` to shadow HKLM.
- **Legacy fallback**: a helper calling
  `Start-Process -FilePath <pwsh> -Verb RunAs`. Used only when Windows Terminal
  is unavailable. `Launch-AdminPwsh.ps1` is copied to
  `%LOCALAPPDATA%\OpenPwshHere\`; it receives the directory as a plain
  positional argument, so no nested `powershell.exe -Command "... ""%V"" ..."`
  quoting is needed (that old HKLM chain broke on spaces, drive roots and
  single quotes, and flashed a Windows PowerShell 5.1 window). Its `-DryRun`
  prints `ChildCommandLine` as JSON for verification without UAC.

UAC behaviour is controlled by
`HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System`:

- `ConsentPromptBehaviorAdmin = 0` — elevate without prompting.
- `= 2` or `= 5` — prompt on the secure desktop or for consent.
- `EnableLUA = 0` — UAC disabled; the process inherits the current token.

Do not substitute `Start-Process wt.exe -Verb RunAs` for the profile approach:
it tries to elevate the packaged application itself, is not the supported
path, and does not use the profile's `-d` directory reliably.

## 5. wt.exe Command Lines Used Here

```
normal : "<wt.exe>" -w -1 -d "%V\."
admin  : "<wt.exe>" -w -1 -p "pwsh (Admin)" -d "%V\."
```

- `wt.exe` is resolved to the stable app-execution-alias path
  `%LOCALAPPDATA%\Microsoft\WindowsApps\wt.exe` (a zero-byte reparse point).
  `HKCU\Software\Microsoft\Windows\CurrentVersion\App Paths\wt.exe` must point
  at a real binary inside `C:\Program Files\WindowsApps\...`. Do not hardcode
  that versioned path — it changes on every Windows Terminal update.
- `-w -1` (or `-w new`) always opens a new window; `-w 0` targets the most
  recently used window. Without a subcommand, `wt` defaults to `new-tab`.
- `-d` is the starting directory and belongs to `new-tab`; `-p` selects the
  profile by name. No `--elevate` CLI switch exists — elevation is a profile
  property.
- Do **not** run `wt.exe` with a real tab from the verifier: PowerShell waits
  for packaged Store applications to exit before returning, which hangs the
  script. `wt.exe --version` is a safe smoke test (`-ProbeWtExe`).
- `settings.json` lives at
  `%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json`.
  It is JSONC-capable, but the installer parses plain JSON with
  `ConvertFrom-Json`; if a user has comments in it, `Auto` mode falls back to
  Legacy. Back up the file before writing and never replace it with a fixed
  template — only add/refresh the one admin profile.

## 6. Windows 11 Menu Behaviour

Windows 11 22H2 and later (including 25H2 builds in the 26100/26200 range)
show a compact first-level context menu. Registry `shell\command` verbs are
legacy extensions and appear under 显示更多选项 / "Show more options"
(Shift+F10 or Shift+right-click). First-level entries require an
`IExplorerCommand` implementation with packaged or sparse-package identity.

Consequently "the item is not in the first menu" is expected behaviour, not a
bug in these verbs. Do not install a CLSID override that disables the modern
menu just to make these verbs visible; that is a machine-wide cosmetic change
unrelated to the repair.

### 6.1 The Third Terminal Entry And The Two-Entry Invariant

Windows Terminal's AppxManifest declares
`desktop4:Extension Category="windows.fileExplorerContextMenus"` with
`desktop5:Verb Id="OpenTerminalHere"` and CLSID
`9f156763-7844-4dc4-b2b1-901f640f5155` (Windows Terminal Preview uses
`02db545a-3e20-46de-83a5-1329b1e88b6b`). This packaged `IExplorerCommand`
appears as 「在终端中打开(T)」in the compact menu. It is **not** a
`shell\command` verb, so it does not appear when enumerating
`Directory\shell`; deleting our six keys or changing
`HKCU\Console\%%Startup` cannot remove it.

Explorer honours
`HKCU\Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked`:
add each CLSID as a `REG_SZ` value (the data can be a label such as
`Windows Terminal`). The per-user list needs no elevation;
`HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked`
is the all-users equivalent, overrides HKCU, and needs administrator rights.
The extension's ClassIndex entry lives under
`HKLM\SOFTWARE\Classes\PackagedCom\ClassIndex\{9f156763-...}` — do not delete
it, since packaged COM activation is shared.

The change takes effect only after restarting the Explorer shell or signing
out/in; reopening one Explorer window may still show the cached menu. The
installer logs exactly which values it added in `backup-*.json` and removes
only those on `-Uninstall`, leaving other applications' Blocked entries alone.
`Test-OpenPwshHere.ps1` proves the invariant by enumerating verbs whose label
contains 在终端中打开 (or whose name starts with `OpenPwshHere`) in HKCU and
HKCR: exactly two per context, named `OpenPwshHere` and `OpenPwshHereAdmin`.

## 7. Diagnosis Checklist

| Symptom | Likely cause |
| --- | --- |
| Item missing entirely | Wrong target key, or Explorer window not reopened |
| Duplicate items | A new verb name was used instead of shadowing the HKLM name |
| Opens in `C:\Windows\System32` | `-d` / `-WorkingDirectory` lost; check the `\.` suffix and argv split |
| Fails only at drive roots | Trailing backslash escaped the closing quote |
| Fails only on paths with spaces | Placeholder not quoted, or nested quoting stripped it |
| Normal opens Windows Terminal, admin opens old console | Admin verb uses `RunAs` and bypasses default terminal delegation; switch both verbs to explicit `wt.exe` |
| Admin window opens but is not elevated | `elevate` absent/false, Windows Terminal older than 1.18, UAC disabled, or filtered token |
| Admin item does nothing (Legacy) | Helper path missing, `-ExecutionPolicy` blocked, or `Start-Process -Verb RunAs` denied |
| A third 「在终端中打开(T)」entry appears | Windows Terminal's packaged IExplorerCommand; block its CLSID under HKCU `Shell Extensions\Blocked` and restart Explorer |
| More than two terminal verbs in 显示更多选项 | Another verb with a 在终端中打开 label in HKCU/HKLM `shell`; inspect the merged HKCR view |
| Old broken command still runs | HKCU shadow not checked in the merged HKCR view |
| Two admin profiles appear | Profile was matched by a different name/GUID; remove duplicates in `settings.json` |

## 8. Verification Boundary

`Test-OpenPwshHere.ps1` detects the installed mode from the registry. In
Windows Terminal mode it checks binary/alias/App Paths, Windows Terminal
version, the `elevate: true` profile (name, GUID uniqueness, commandline,
`startingDirectory`, cloned font), all six keys and labels, icons, shield flag,
exact command strings, HKCR shadowing and Windows argv splitting of `-w/-p/-d`
against three path shapes. In Legacy mode it additionally exercises the helper
`-DryRun` chain and launches real `pwsh.exe` processes. Both modes assert
exactly two terminal verbs per context in HKCU and HKCR and check that the
packaged Windows Terminal CLSIDs are in the per-user `Blocked` list.

It does **not** click an Explorer menu, trigger a UAC prompt, or observe an
elevated Windows Terminal window. Those are manual acceptance steps. Report a
verifier PASS as "static + component verified", never as "GUI verified".

## 9. Rollback

`Install-OpenPwshHere.ps1 -Uninstall` deletes the six HKCU verb keys, the
Legacy helper, and only the admin Windows Terminal profile it created (matched
by fixed GUID only). It also removes only the `Blocked` values recorded in
the newest `backup-*.json`. After repeated installs, compare with the original backup and verify that the packaged entry returned.
Timestamped `backup-*.json` files in the install
directory record the previous per-user registry values;
`wt-settings-*.json` / `wt-settings-uninstall-*.json` are byte-for-byte copies
of `settings.json` before each edit, so the user's terminal configuration can
be restored manually. Removing the HKCU keys re-exposes the original HKLM
entries, so uninstalling restores the previous (broken) state rather than a
clean machine.
