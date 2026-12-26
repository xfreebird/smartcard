# eSemnBun Windows installers

The local build produces **two unsigned MSIs** and one ZIP containing both. Extract the ZIP and install one MSI. Windows Installer requires separate architecture declarations. [Microsoft Template Summary](https://learn.microsoft.com/en-us/windows/win32/msi/template-summary)

| Desktop | Minimum | Recommended .NET Framework |
| --- | --- | --- |
| Windows 7 | SP1, build 7601, KB2533623 or a superseding update, Framework 4.6.1 | 4.8 |
| Windows 8 | Build 9200, Framework 4.6.1 | 4.6.1 |
| Windows 8.1 | Build 9600 with KB2919355 or later, Framework 4.6.1 | 4.8 |

Use **x86** on 32-bit Windows and for 32-bit middleware on 64-bit Windows. Use **x64** on 64-bit Windows with 64-bit middleware. Windows RT and ARM are excluded. The MSI contains no drivers, middleware, OS updates or Framework installer. These systems have reached end of support. See the [desktop requirements and test status](../README.md).

Setup checks the Windows workstation version, service pack and the Framework Release DWORD (minimum 394271 on these desktops). The Windows 7 loader checks use the published kernel32.dll GDR and LDR revisions 17617 and 21728. The Windows 8.1 Update check uses revision 17031. File versions are proxies for the relevant updates. A version match alone cannot establish driver compatibility. The upper bound also excludes newer Windows versions that report 603 to MSI. [Framework release values](https://learn.microsoft.com/en-us/dotnet/framework/install/how-to-determine-which-versions-are-installed), [KB2533623 file versions](https://support.microsoft.com/help/2533623), [KB2919355 file list](https://download.microsoft.com/download/9/a/d/9ad31784-5df2-414b-8073-c566104d9956/file%20information%20for%202919355.csv), [MSI version and language comparison](https://learn.microsoft.com/en-us/windows/win32/msi/signature-table), [VersionNT on newer Windows](https://learn.microsoft.com/en-us/troubleshoot/windows-client/application-management/versionnt-value-for-windows-10-server).

## Installation and removal

Installation applies to the current account. Close eSemnBun from its notification icon first. Setup creates Start menu entries for the app and Settings. The desktop shortcut is optional. A silent install with a desktop shortcut uses the following command.

~~~bat
msiexec /i eSemnBun-Windows7-0.2.23-x64.msi /qn DESKTOPSHORTCUT=1
~~~

The application directory is `%LOCALAPPDATA%\Programs\eSemnBun Compatibility`. The CLI has its own folder because the two executable names differ only by case. The installer leaves PATH alone.

~~~bat
"%LOCALAPPDATA%\Programs\eSemnBun Compatibility\cli\esemnbun.exe" --help
~~~

Start the app to register its fixed taskbar actions. In **Settings**, enable Explorer actions, sign-in startup and the card monitor individually if desired. The monitor runs under the signed-in user. Setup never starts the app, installs a system service or enables experimental USB clients. The user must also enable the appropriate installed client for Java 5110 or CryptoMate64. [Device requirements](../README.md#devices-and-permissions)

Programs and Features can remove the app. The final uninstall attempts to remove the current user's startup and Explorer commands only when they still identify this exact copy. It preserves documents, history, protected settings, paired devices, saved PINs and separately imported bridge identities. If local policy prevents cleanup, disable those options in Settings before uninstalling. An upgrade keeps those registrations. A newer version replaces the installed version for the same user. To switch architectures at the same version, remove the first package before installing the second. The modern WinUI product uses a separate upgrade identity and directory.

## Prepare an offline build

Use Python 3.9+ after restoring the legacy Core packages and building the matching Release binaries. The host needs the restored net461 dependency files and their licenses. Stage a clean folder containing these paths for **each** of x86 and x64.

~~~text
x86/
  app/
    eSemnBun.exe
    eSemnBun.exe.config
    MoldSign.Legacy.Core.dll
    <net461 dependency DLLs>
    native/pdfium.dll
    licenses/<21 PDFium notices>
  cli/
    esemnbun.exe
    esemnbun.exe.config
    MoldSign.Legacy.Core.dll
    <same net461 dependency DLLs>
~~~

The script ignores PDBs and rejects extra files, mismatched dependencies, misplaced binaries, missing notices and mismatched PDFium hashes. It adds the managed dependency notices and embedded font license. With no `--payload` it reads the SDK's `App` and `Cli` outputs under `bin/<arch>/Release/net461`.

From the repository root, use new output folders under ignored local storage.

~~~sh
python3 windows/legacy/Installer/stage.py --payload .local/release-payload \
  --version 0.2.23 --out .local/msi-kit
~~~

The only online step downloads the pinned [WiX 3.14.1 binary ZIP](https://github.com/wixtoolset/wix3/releases/tag/wix3141rtm). Pass `--wix-zip /path/to/wix314-binaries.zip` to stage offline. Both paths require the same SHA-256 digest. This archived toolset runs on the build guest and produces a plain MSI. Its tool binaries stay in the kit.

- For an upgrade exercise, add `--previous-version 0.2.21` to build test packages carrying the same binaries with earlier MSI version metadata. These are synthetic upgrade fixtures.
- The default kit excludes HTTPS identities. When explicitly authorized, add `--include-tls` with `--payload` and supply the same `app/localhost.p12` in each architecture. Each executable receives a copy next to it. The app validates the identity when it is used. Setup never imports it into a Windows certificate store. Use synthetic identities only in test guests. Keep all kits, packages and ZIPs containing a real bridge identity private.

Copy the kit to a fresh writable directory on an offline Windows build machine with .NET Framework 4.8, Windows Script Host, Windows Installer 5.0 and certutil. Run `build.cmd` as the test user. The script uses Framework's compiler for the per-user cleanup action, links with WiX and reads the MSI database to check architecture, product codes, version, embedded cabinet and payload. No global WiX installation is required. Copy the entire `out` directory back, including its SHA-256 sidecars.

~~~sh
python3 windows/legacy/Installer/collect.py --input .local/msi-out \
  --version 0.2.23 --out .local/msi-packages
~~~

Collection verifies the two transfer digests and writes `eSemnBun-Windows7-0.2.23-x86.msi`, `eSemnBun-Windows7-0.2.23-x64.msi`, `eSemnBun-Windows7-0.2.23.zip` and `SHA256SUMS`. The compatibility projects have their own version in [Directory.Build.props](../Directory.Build.props), allowing these packages to upgrade the earlier local 0.2.22 packages. The modern Windows version remains unchanged. Digests detect accidental corruption. They do not establish a publisher identity. No code signing or upload occurs.

## Check on an isolated desktop

Run `python3 -B windows/legacy/Installer/test_installer.py` on the host for the offline staging, rejection and collection checks. These synthetic fixtures exercise the scripts only.

Use a fresh synthetic account without physical readers, credentials, paired devices or network access. For each architecture, test first install, app launch, CLI help, preview of a synthetic PDF, shortcuts, upgrade, blocked downgrade and removal. Check that a deliberately unrelated Run value and a synthetic document remain after removal. For owned entries, opt into the relevant options in Settings, quit from the tray, confirm the upgrade preserves them and confirm final removal clears them. Treat x86 under WOW64 as a separate result from testing a 32-bit OS.
