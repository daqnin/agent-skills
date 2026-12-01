# Session Preset Manifests

Use a session preset manifest only when the user explicitly asks the portable Xshell package to include named SSH sessions. A preset carries connection metadata but never credentials.

## Schema

The manifest is a JSON array. Each item accepts exactly these fields:

```json
[
  {
    "Folder": "Example Environment",
    "Name": "Application 192.0.2.10",
    "Host": "192.0.2.10",
    "Port": 22,
    "UserName": "deploy",
    "Description": "Example environment - application node"
  }
]
```

- `Folder` and `Name` become one directory and one `.xsh` file under `Data/8/Xshell/Sessions/`.
- `Host` accepts a DNS name or IPv4 address.
- `Port` is an integer from 1 through 65535.
- `Description` is the displayed session description.
- `UserName` is the connection account. It is not a license identity.

Unknown fields are rejected. The builder creates the folder and expands it in Xshell's session manager.

## Security Boundary

Do not add password, passphrase, private key, proxy, expect/send, startup script, remote command, master-password or credential fields to this manifest. The generated `.xsh` files contain only `SessionInfo`, `CONNECTION`, `CONNECTION:AUTHENTICATION`, `TERMINAL` and `TERMINAL:WINDOW`.

The verifier rejects sensitive fields and checks that the archived host, port and user name match the manifest. It also rejects any session file not declared by the manifest.

Connection metadata is sensitive in customer environments. Include hosts only when the user explicitly requests a preloaded package, and keep that package private.

## Command

```powershell
& .\scripts\build.ps1 `
  -XshellPath 'D:\NetSarang\Xshell 8' `
  -XftpPath 'D:\NetSarang\Xftp 8' `
  -ProfilePath 'E:\Profiles\NetSarang\8' `
  -OutputDirectory 'E:\Work\outputs\NetSarang-noadmin' `
  -BridgeDirectory 'E:\Work\.cache\netsarang-bridge' `
  -SessionPresetPath 'E:\Work\session-presets.json' `
  -PreservePersonalRegistration
```

The builder always forces `CopyOnSelect=1`, `OpenSftpAsTab=1` and `ShowFileManagerTab=1` in the portable Xshell defaults.
