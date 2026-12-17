# Administrator policies (Windows)

By default an agent manages DeskTrack's configuration: `config.json` lives in
the agent's profile, and **Upload configuration** in the tray replaces it (only
`https://` servers, after a confirmation that shows the address).

On managed machines an administrator can take this over with two registry
values. Both are optional: without them the app works as before and nothing
needs to be set up.

| Value | What the administrator controls |
| --- | --- |
| `ConfigFile` | the whole configuration (recommended) |
| `ServerUrl` | only the server address; other settings stay in the agent's `config.json` |

Both live under `HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Webitel\DeskTrack`. Only
administrators can write there, so a standard user cannot change or remove
them. When either is set, **Upload configuration** is hidden from the tray.

The values must be in the 64-bit registry view. Tools that run as 32-bit
processes write to `WOW6432Node` instead, and the app does not read it there
(see the examples below).

The app reads the values at start: restart DeskTrack after setting, changing or
removing them.

## ConfigFile: the whole configuration

| | |
| --- | --- |
| Value name | `ConfigFile` |
| Type | `REG_SZ`, or `REG_EXPAND_SZ` to use variables such as `%ProgramData%` |
| Data | full path of the configuration file, e.g. `C:\ProgramData\Webitel\DeskTrack\config.json` |

With `ConfigFile` set:

- the app reads only this file; the agent's own `config.json` is ignored;
- the file is checked in full (server, telemetry, ICE servers); any mistake
  stops the app with *Please contact your administrator* and the reason;
- the app does not start if the file is missing, is on a network drive, or if
  the agent's account could change, replace or re-permission it or a folder
  above it (every folder on the path must be owned by Administrators, SYSTEM or
  TrustedInstaller). These checks are skipped when the agent runs as an
  administrator, who can change the policy anyway.

### 1. Put the file in place (elevated PowerShell)

```powershell
$dir = "$env:ProgramData\Webitel\DeskTrack"
New-Item -ItemType Directory -Path $dir -Force | Out-Null
Copy-Item .\config.json "$dir\config.json"
# Administrators and SYSTEM may change it; everyone else may only read it.
icacls $dir /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX'
# Owned by the Administrators group, not by the account that ran this.
icacls "$env:ProgramData\Webitel" /setowner '*S-1-5-32-544' /T /C
```

The same `config.json` format as the agent's file is used (see the
[README](../README.md#configuration)).

### 2. Set the value

One machine (elevated command prompt):

```
reg add "HKLM\SOFTWARE\Policies\Webitel\DeskTrack" /v ConfigFile /t REG_SZ /d "C:\ProgramData\Webitel\DeskTrack\config.json" /f /reg:64
```

Group Policy: **Computer Configuration → Preferences → Windows Settings →
Registry → New → Registry Item**, Action `Update`, Hive `HKEY_LOCAL_MACHINE`,
Key Path `SOFTWARE\Policies\Webitel\DeskTrack`, Value name `ConfigFile`, type
`REG_SZ`, data `C:\ProgramData\Webitel\DeskTrack\config.json`. The file itself
can be copied with **Preferences → Windows Settings → Files**.

Intune: see [the script below](#intune).

### Changing the configuration later

Edit or replace `C:\ProgramData\Webitel\DeskTrack\config.json` as an
administrator and restart DeskTrack on the machine.

## ServerUrl: only the server

| | |
| --- | --- |
| Value name | `ServerUrl` |
| Type | `REG_SZ` |
| Data | the server address, `https://` only, e.g. `https://your-host.webitel.com` |

The server from the registry is used instead of `server.baseUrl`; the other
settings still come from the agent's `config.json`, which the agent can edit;
without that file the app starts with default settings. If `ConfigFile` is set
too, `ServerUrl` overrides the server in that file.

```
reg add "HKLM\SOFTWARE\Policies\Webitel\DeskTrack" /v ServerUrl /t REG_SZ /d https://your-host.webitel.com /f /reg:64
```

## Intune

**Devices → Scripts and remediations → Platform scripts → Add → Windows 10 and
later**, with:

- Run this script using the logged on credentials: **No**
- Run script in 64 bit PowerShell Host: **Yes**

```powershell
$dir = "$env:ProgramData\Webitel\DeskTrack"
New-Item -ItemType Directory -Path $dir -Force | Out-Null
@'
{ "server": { "baseUrl": "https://your-host.webitel.com" } }
'@ | Set-Content -Path "$dir\config.json" -Encoding UTF8
icacls $dir /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX'
# Owned by the Administrators group, not by the account that ran this.
icacls "$env:ProgramData\Webitel" /setowner '*S-1-5-32-544' /T /C

$key = 'HKLM:\SOFTWARE\Policies\Webitel\DeskTrack'
New-Item -Path $key -Force | Out-Null
Set-ItemProperty -Path $key -Name ConfigFile -Value "$dir\config.json" -Type String
```

Put your full configuration between the `'@` lines.

## Checking it

```
reg query "HKLM\SOFTWARE\Policies\Webitel\DeskTrack" /reg:64
```

After a restart of DeskTrack:

- **Upload configuration** is gone from the tray menu;
- the login window shows the server address above the page.

## Removing it

```
reg delete "HKLM\SOFTWARE\Policies\Webitel\DeskTrack" /v ConfigFile /f /reg:64
reg delete "HKLM\SOFTWARE\Policies\Webitel\DeskTrack" /v ServerUrl /f /reg:64
```

Restart DeskTrack: the agent's own `config.json` is used again and **Upload
configuration** is back.

## Troubleshooting

The setup page shows the reason, and the app log (`Documents\logs\app.log` in
the agent's profile) has it in an `[AppConfig] Configuration rejected` line.

| Reason on the setup page | Fix |
| --- | --- |
| *the configuration file set by the administrator (…ConfigFile) must be a full path* | Set `ConfigFile` to a full path such as `C:\ProgramData\Webitel\DeskTrack\config.json`, as a string value. |
| *the configuration file set by the administrator was not found* | Copy the file to that path, or fix the path. |
| *… must be on a local drive* | Copy the file to a local folder such as `C:\ProgramData\Webitel\DeskTrack` (Group Policy: **Preferences → Files**). |
| *… is in a location not owned by administrators: (path) (owner …)* | The named file or folder is owned by a user account. Run `icacls "C:\ProgramData\Webitel" /setowner *S-1-5-32-544 /T /C` from an elevated prompt. |
| *… is reached through a link* | A folder on the path is a junction or symbolic link. Replace it with a real folder. |
| *… can be changed by this user: (path) (right)* | The agent's account has that right on the named file or folder. Apply the `icacls` commands from step 1. |
| *the server set by the administrator (…ServerUrl) must be an https:// address* | Fix `ServerUrl`. |
| a field name, e.g. *"webrtc.iceTransportPolicy" must be "all" or "relay"* | Fix that field in the administrator's file. |

If a value is set but the agent still sees **Upload configuration**, the value
is under `WOW6432Node` (written by a 32-bit tool) or the app was not restarted.
