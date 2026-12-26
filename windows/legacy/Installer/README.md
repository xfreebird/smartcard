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
msiexec /i eSemnBun-Windows7-0.2.24-x64.msi /qn DESKTOPSHORTCUT=1
~~~

The application directory is `%LOCALAPPDATA%\Programs\eSemnBun Compatibility`. The CLI has its own folder because the two executable names differ only by case. The installer leaves PATH alone.

~~~bat
"%LOCALAPPDATA%\Programs\eSemnBun Compatibility\cli\esemnbun.exe" --help
~~~

Start the app to register its fixed taskbar actions. In **Settings**, enable Explorer actions, sign-in startup and the card monitor individually if desired. The monitor runs under the signed-in user. Setup never starts the app, installs a system service or enables experimental USB clients. The user must also enable the appropriate installed client for Java 5110 or CryptoMate64. [Device requirements](../README.md#devices-and-permissions)

Programs and Features can remove the app. The final uninstall attempts to remove the current user's startup and Explorer commands only when they still identify this exact copy. It preserves documents, history, protected settings, paired devices, saved PINs and separately imported bridge identities. If local policy prevents cleanup, disable those options in Settings before uninstalling. An upgrade keeps those registrations. A newer version replaces the installed version for the same user. To switch architectures at the same version, remove the first package before installing the second. The modern WinUI product uses a separate upgrade identity and directory.

## Prepare an offline build

### Supported Windows build host

The supported build route uses PowerShell 7, Python 3.12 and the .NET SDK selected by `windows/global.json` on a current Windows host. CI pins `windows-2022` and runs this same driver. The SDK restores the Framework 4.6.1 reference assemblies; the host does not need a 4.6.1 runtime. The installed newer Framework runtime runs the synthetic smoke program. Its recorded result is separate from acceptance on Windows 7, 8 and 8.1. [GitHub hosted Windows runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners), [Microsoft SDK targeting-pack restore](https://github.com/dotnet/sdk/blob/v10.0.100/src/Tasks/Microsoft.NET.Build.Tasks/targets/Microsoft.NET.Sdk.FrameworkReferenceResolution.targets)

From the repository root, use a fresh output directory. This runs the offline net10 fixture tests, compiles both net461 architectures, runs bounded synthetic signing and preview checks, and builds the two unsigned MSIs and ZIP. No reader, token, user PIN, real signing identity or network PKI service is used. The pinned dependency downloads happen before the synthetic checks.

~~~powershell
pwsh -File windows/legacy/package.ps1 -Output .local/legacy-ci
~~~

The output contains `packages/`, the prepared `kit/`, synthetic `evidence/` and `build-provenance.json`. Provenance identifies the source commit and tracked-change status, version/configuration, SDK, architectures, host OS/Framework, runner image where present, completed checks and hashes. The kit includes pinned build tools and dependency notices. It contains no bridge identity unless supplied explicitly. CI artifacts expire after one day, or seven for a desktop preview, and never become public Release assets automatically.

### Local Authenticode handoff

Prepare without linking when an authorized release needs Certum signatures inside the MSI.

~~~powershell
pwsh -File windows/legacy/package.ps1 -PrepareOnly -Output .local/legacy-prepared
~~~

Supply `-BridgeIdentity <approved-local-PKCS12>` only when explicitly preparing a distribution with that resource. The driver copies the same identity into both process directories through the existing strict staging checks. Keep the complete output private. The driver never reads a bridge identity automatically or imports one into a certificate store.

1. Keep `kit/build-provenance.json`, `kit/prepared-inputs.json` and the unsigned source copies together. Move a copy of the prepared kit to the local signing machine. A CI kit retains the same prepared-input provenance even after its separate unsigned validation MSI was linked, so the exact built binaries can be reused without compilation.
2. Apply timestamped Authenticode to the product EXE/DLL files under `kit/payload` and both `kit/work/ShellCleanup-*.exe` helpers. Every shipped EXE/DLL must have a valid timestamped signature; an existing valid third-party signature may be preserved. Product and cleanup signatures must use the intended publisher certificate. Follow [Certum signing](../../../.agents/skills/esemnbun-certum-sign/SKILL.md), including independent verification and certificate binding.
3. Return the signed kit and its original provenance to a supported Windows host. Use a fresh collection output.

~~~powershell
pwsh -File windows/legacy/package.ps1 -PreparedKit .local/legacy-prepared/kit `
  -ExpectedSignerSha256 <64-hex-publisher-certificate-digest> -Output .local/legacy-linked
~~~

Before linking, the driver copies the kit to the fresh output, excluding any earlier MSI outputs and WiX objects. It compares the manifest against the original provenance and checks every prepared input. Only the PE checksum, Authenticode directory, trailing certificate table and up to seven alignment bytes may differ from the recorded executable. This byte binding does not establish a signature's validity; Windows separately requires valid timestamped Authenticode, and the product/cleanup certificate must match the supplied SHA-256. Configurations, notices, bridge bytes and file membership must remain unchanged. The linker reuses the already signed cleanup helpers and never recompiles them in this phase.

The collected MSI remains unsigned at this stage. Sign the exact final MSI copies locally with Certum, verify the publisher, integrity, timestamp and trust chain independently, then regenerate the MSI sidecars, ZIP and `SHA256SUMS` from those final bytes. `collect.py` accepts a plain SHA-256 line in each `.msi.sha256` sidecar, as well as certutil output. It verifies transfer digests, not Authenticode. Keep the final signature verification evidence with the source/run provenance. No driver, script or CI step signs or publishes anything automatically.

### Offline kit preparation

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
  --version 0.2.24 --out .local/msi-kit
~~~

The only online step downloads the pinned [WiX 3.14.1 binary ZIP](https://github.com/wixtoolset/wix3/releases/tag/wix3141rtm). Pass `--wix-zip /path/to/wix314-binaries.zip` to stage offline. Both paths require the same SHA-256 digest. This archived toolset runs on the build guest and produces a plain MSI. Its tool binaries stay in the kit.

- For an upgrade exercise, add `--previous-version 0.2.21` to build test packages carrying the same binaries with earlier MSI version metadata. These are synthetic upgrade fixtures.
- The default kit excludes HTTPS identities. When explicitly authorized, add `--include-tls` with `--payload` and supply the same `app/localhost.p12` in each architecture. Each executable receives a copy next to it. The app validates the identity when it is used. Setup never imports it into a Windows certificate store. Use synthetic identities only in test guests. Keep all kits, packages and ZIPs containing a real bridge identity private.

Copy the kit to a fresh writable directory on an offline Windows build machine with .NET Framework 4.8, Windows Script Host, Windows Installer 5.0 and certutil. Run `build.cmd` as the test user. It prepares both per-user cleanup actions if needed, links with WiX and reads the MSI database to check architecture, product codes, version, embedded cabinet and payload. `build.cmd prepare` compiles the cleanup helpers separately; `build.cmd signed <publisher-certificate-SHA256>` requires the prepared, timestamped signed payload and helpers. Use the supported-host driver above for the complete manifest/provenance binding. No global WiX installation is required. Copy the entire `out` directory back, including its SHA-256 sidecars.

~~~sh
python3 windows/legacy/Installer/collect.py --input .local/msi-out \
  --version 0.2.24 --out .local/msi-packages
~~~

Collection verifies the two transfer digests and writes `eSemnBun-Windows7-0.2.24-x86.msi`, `eSemnBun-Windows7-0.2.24-x64.msi`, `eSemnBun-Windows7-0.2.24.zip` and `SHA256SUMS`. The compatibility projects have their own version in [Directory.Build.props](../Directory.Build.props), allowing these packages to upgrade the earlier local 0.2.22 packages. The modern Windows version remains unchanged. Digests detect accidental corruption. They do not establish a publisher identity. No code signing or upload occurs.

For a future public release, use a tag that matches the compatibility package version. For example, publish the 0.2.24 MSI and ZIP files only under `v0.2.24`. The downloads generator requires each filename's version to match its own release tag. It carries forward older modern Windows packages from their original release and keeps compatibility packages out of the modern update feed.

## Check on an isolated desktop

Run `python3 -B windows/legacy/Installer/test_installer.py` on the host for the offline staging, rejection and collection checks. These synthetic fixtures exercise the scripts only.

Use a fresh synthetic account without physical readers, credentials, paired devices or network access. For each architecture, test first install, app launch, CLI help, preview of a synthetic PDF, shortcuts, upgrade, blocked downgrade and removal. Check that a deliberately unrelated Run value and a synthetic document remain after removal. For owned entries, opt into the relevant options in Settings, quit from the tray, confirm the upgrade preserves them and confirm final removal clears them. Treat x86 under WOW64 as a separate result from testing a 32-bit OS.
