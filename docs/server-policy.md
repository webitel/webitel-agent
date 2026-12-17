# Pinning the server (Windows, administrators)

By default an agent can switch DeskTrack to another server with **Upload
configuration** in the tray (only `https://` servers, after a confirmation that
shows the address). On managed machines an administrator can pin the server
instead, so agents cannot change it.

This is optional. Without the policy value the app works as before; nothing
needs to be set up.

## What the policy does

| | Without the policy | With the policy |
| --- | --- | --- |
| Server used | `server.baseUrl` from `config.json` | `ServerUrl` from the registry |
| **Upload configuration** in the tray | shown | hidden |
| Who can change the server | the agent, with confirmation | only an administrator |
| `config.json` | required | optional; other settings still come from it |

Only administrators can write under `HKLM\SOFTWARE\Policies`, so a standard
user cannot change or remove the value.

## Value

| | |
| --- | --- |
| Key | `HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Webitel\DeskTrack` |
| Value name | `ServerUrl` |
| Type | `REG_SZ` (string) |
| Data | the server address, `https://` only, e.g. `https://your-host.webitel.com` |

The value must be in the 64-bit registry view. Tools that run as 32-bit
processes write to `WOW6432Node` instead, and the app does not read it there
(see the examples below).

The app reads the value at start: restart DeskTrack after setting, changing or
removing it.

## Setting it

### One machine (elevated command prompt)

```
reg add "HKLM\SOFTWARE\Policies\Webitel\DeskTrack" /v ServerUrl /t REG_SZ /d https://your-host.webitel.com /f /reg:64
```

### Group Policy

**Computer Configuration → Preferences → Windows Settings → Registry → New →
Registry Item**:

- Action: `Update`
- Hive: `HKEY_LOCAL_MACHINE`
- Key Path: `SOFTWARE\Policies\Webitel\DeskTrack`
- Value name: `ServerUrl`
- Value type: `REG_SZ`
- Value data: `https://your-host.webitel.com`

Link the GPO to the OU with the agents' computers, then run `gpupdate /force`
or wait for the next refresh.

### Intune

**Devices → Scripts and remediations → Platform scripts → Add → Windows 10 and
later**, with:

- Run this script using the logged on credentials: **No**
- Run script in 64 bit PowerShell Host: **Yes**

```powershell
$key = 'HKLM:\SOFTWARE\Policies\Webitel\DeskTrack'
New-Item -Path $key -Force | Out-Null
Set-ItemProperty -Path $key -Name ServerUrl -Value 'https://your-host.webitel.com' -Type String
```

## Checking it

```
reg query "HKLM\SOFTWARE\Policies\Webitel\DeskTrack" /v ServerUrl /reg:64
```

After a restart of DeskTrack:

- **Upload configuration** is gone from the tray menu;
- the login window shows the pinned server address above the page.

## Removing it

```
reg delete "HKLM\SOFTWARE\Policies\Webitel\DeskTrack" /v ServerUrl /f /reg:64
```

Restart DeskTrack: the server from `config.json` is used again and **Upload
configuration** is back.

## Troubleshooting

The app log is `Documents\logs\app.log` in the agent's profile.

| Symptom | Cause |
| --- | --- |
| Setup page says *Please contact your administrator* | `ServerUrl` is not an `https://` address, or is not a string value. The log has `[AppConfig] Configuration rejected` or `[Policy] ServerUrl is not a usable string`. Fix the value and restart the app. |
| The value is set but the agent can still upload a config | The value is under `WOW6432Node` (written by a 32-bit tool), or the app was not restarted. Set it with `/reg:64` or 64-bit PowerShell. |
| The app uses the old server | DeskTrack was not restarted after the change. |
