Dim fso
Dim shell
Dim baseDir
Dim powershell
Dim command

Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")
baseDir = fso.GetParentFolderName(WScript.ScriptFullName)
powershell = shell.ExpandEnvironmentStrings("%SystemRoot%") & _
    "\System32\WindowsPowerShell\v1.0\powershell.exe"
command = powershell & " -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File " & _
    Chr(34) & baseDir & "\open-tailscale.ps1" & Chr(34)

shell.Run command, 0, False
