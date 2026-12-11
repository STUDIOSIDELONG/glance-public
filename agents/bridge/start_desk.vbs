' Logon launcher for the bridge desk (docs/BRIDGE.md). Run by the "GLANCE bridge desk"
' shortcut in the Startup folder. VBScript rather than .cmd so no console window flashes.
' Starts pythonw tools\bridge\desk.py hidden at BelowNormal priority (his PC runs the game
' and Discord too), and does nothing if a desk.py process is already up, because two desks
' would race on the same mailbox. Exit code 2 = already running, 0 = started.
Option Explicit
Dim fso, sh, root, pyw, procs, p
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
root = fso.GetParentFolderName(fso.GetParentFolderName(fso.GetParentFolderName(WScript.ScriptFullName)))
pyw = "pythonw.exe"  ' from PATH; set a full path if yours is elsewhere

Set procs = GetObject("winmgmts:\\.\root\cimv2").ExecQuery( _
  "SELECT CommandLine FROM Win32_Process WHERE Name='pythonw.exe' OR Name='python.exe'")
For Each p In procs
  If Not IsNull(p.CommandLine) Then
    If InStr(1, p.CommandLine, "desk.py", vbTextCompare) > 0 Then WScript.Quit 2
  End If
Next

sh.CurrentDirectory = root
sh.Run "cmd /c start """" /belownormal """ & pyw & """ tools\bridge\desk.py", 0, False
WScript.Quit 0
