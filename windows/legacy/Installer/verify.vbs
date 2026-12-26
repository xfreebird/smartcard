' Read the linked MSI as a database. Never run or install it to inspect its contents.
Option Explicit
Dim args, path, engine, db, summary, platform, view, row, count, names, component, name
Set args = WScript.Arguments
If args.Count <> 6 Then WScript.Quit 2
path = CreateObject("Scripting.FileSystemObject").GetAbsolutePathName(args(0))
Set engine = CreateObject("WindowsInstaller.Installer")
Set db = engine.OpenDatabase(path, 0)
Set summary = db.SummaryInformation(0)
platform = "Intel"
If args(1) = "x64" Then platform = "x64"
Check summary.Property(7) = platform & ";1033"
Check GetProperty("ProductName") = "eSemnBun"
Check GetProperty("ProductVersion") = args(2)
Check GetProperty("ProductCode") = "{" & args(3) & "}"
Check GetProperty("UpgradeCode") = "{" & args(4) & "}"
Check GetProperty("ALLUSERS") = ""

Set view = db.OpenView("SELECT `Cabinet` FROM `Media`")
view.Execute
Set row = view.Fetch
If row Is Nothing Then WScript.Quit 1
Check Left(row.StringData(1), 1) = "#"
Set row = view.Fetch
If Not row Is Nothing Then WScript.Quit 1
view.Close

Set names = CreateObject("Scripting.Dictionary")
Set view = db.OpenView("SELECT `Component_`, `FileName` FROM `File`")
view.Execute
count = 0
Do
    Set row = view.Fetch
    If row Is Nothing Then Exit Do
    component = row.StringData(1)
    name = row.StringData(2)
    name = Mid(name, InStr(name, "|") + 1)
    names.Add component & "\" & name, True
    count = count + 1
Loop
view.Close
Check count = CInt(args(5))
Check names.Exists("AppFiles\eSemnBun.exe")
Check names.Exists("CliFiles\esemnbun.exe")
Check names.Exists("PdfiumFiles\pdfium.dll")
Check names.Exists("NoticeFiles\LICENSE")
Check names.Exists("NoticeFiles\pdfium.txt")
Check names.Exists("AppFiles\localhost.p12") = names.Exists("CliFiles\localhost.p12")
WScript.Echo "MSI architecture, identity, embedded cabinet and file table verified."
WScript.Quit 0

Function GetProperty(key)
    Dim query, record
    Set query = db.OpenView("SELECT `Value` FROM `Property` WHERE `Property` = '" & key & "'")
    query.Execute
    Set record = query.Fetch
    GetProperty = ""
    If Not record Is Nothing Then GetProperty = record.StringData(1)
    query.Close
End Function

Sub Check(result)
    If Not result Then
        WScript.Echo "The linked MSI failed validation."
        WScript.Quit 1
    End If
End Sub
