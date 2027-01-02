# Package distribution (desktop app and CLI)

User installation instructions: https://esemnbun.md/downloads/

- Homebrew: reuse `xfreebird/homebrew-utils`, formula `esemnbun-cli` (macOS 15+, ARM64 and Intel).
- Scoop: `bucket/esemnbun-cli.json` in the same repository, standalone Windows x64 CLI.
- Chocolatey: `esemnbun-cli` package with the digest-verified executable embedded published as a release `.nupkg`. Download into an empty directory and run `choco install esemnbun-cli --source . --yes`. No community-catalog account/key is configured; do not claim a default-source/community listing.
- APT: signed repository at `/packages/apt` with the desktop app (`esemnbun`) and the CLI (`esemnbun-cli`), for amd64 and arm64. Use a dedicated `signed-by` keyring. Current binaries target Ubuntu 24.04 / compatible Debian 13 libraries.
- DNF: signed RPMs and signed repository metadata at `/packages/rpm/x86_64` and `/packages/rpm/aarch64`, the same two packages. `esemnbun.repo` names `rpm/$basearch`, so one file serves both architectures; both `gpgcheck` and `repo_gpgcheck` remain enabled. Compatible RPM systems can use the same repository if dependencies resolve.
- Arch: generated `PKGBUILD` (CLI); inspect and run `makepkg -si`. Not yet submitted to AUR. It names ARM64 from the first full release that has the ARM64 archive.
- Other Linux: release tar archive with the CLI, for each architecture. Requires glibc/OpenSSL/libcurl/PCSC; not an Alpine/musl build.

Up to 0.2.28 the repositories held the CLI for x86-64 alone. The desktop app and ARM64 arrive with 0.2.28.1, and the Downloads page names only what the published repositories hold: the website build reads that from the verified repository archive (`website/src/data/package-release.json`, `linux`). ARM64 packages are required from 0.2.28.1 on (`ARM64_SINCE` in [`scripts/packages/feed.py`](../../scripts/packages/feed.py)): a later release without them waits, so the repository of the people on ARM64 is never replaced by one without their packages.

## Package revisions (x.y.z.r)

A release `x.y.z.r` (0.2.28.1) is a **package revision** of `x.y.z`: the same apps in new Linux packages. It is how a packaging change reaches APT and DNF users without a new version of every app. Apple marketing versions and Windows Installer use three parts, so a revision never holds files of another platform.

- The release holds the Linux packages only: the desktop and CLI `.deb` and `.rpm` and the CLI archive, for each architecture. Dispatch Release with `only=linux` and `tag=v<x.y.z.r>`; any other combination is refused before a build starts.
- APT and DNF install `x.y.z.r`. Homebrew, Scoop, Chocolatey and the Arch `PKGBUILD` stay the definitions published with `x.y.z`: the workflow writes none for a revision, skips the Chocolatey job, and fills `downloads/v<x.y.z>/` from the release `x.y.z` again. `version.json` says `{"version": "x.y.z", "packages": "x.y.z.r", "definitions_sha256": …}`; the tap's updater reads `version` and sees nothing new.
- The update channel of the desktop apps (`/updates/*.json`) stays `x.y.z`: the apps up to 0.2.28 read three parts, and a revision is not a new app. The GNOME app from 0.2.28.1 on reads its own four-part version and places it between `x.y.z` and the next version.
- `x.y.z` must already carry its own feeds (definitions archive and Chocolatey package). A revision of a release without them waits.

## Automation

`CLI package repositories` runs after a successful Release workflow, weekly, or manually. It selects a complete stable release (`scripts/packages/feed.py select` lists what is still missing) and verifies upstream asset SHA-256 digests. Missing assets defer publication without replacing existing feeds. The repositories are built and signed once, on x86-64 ([`build-repositories.sh`](../../scripts/packages/build-repositories.sh)), then installed the way a person installs them ([`verify-repositories.sh`](../../scripts/packages/verify-repositories.sh)) on an x86-64 and an ARM64 runner: APT installs and runs the CLI on Ubuntu and resolves the desktop app's dependencies; a clean Fedora container takes the published `esemnbun.repo`, checks package and repository signatures and installs the desktop app and the CLI with `dnf`. RPM signatures of every architecture are also checked against an isolated RPM database. Nothing is uploaded until both architectures pass. A Windows job packs Chocolatey and checks installation, CLI execution and uninstallation. No test invokes card signing or configures unattended signing.

The Homebrew formula, the Scoop manifest and the Arch `PKGBUILD` download the CLI archives and `LICENSE` from `esemnbun.md/packages/downloads/vVERSION/`. That was chosen while the source repository was private; the repository is public now, and the Downloads page links to the release files on GitHub. The definitions already published still name the website, so those files stay there for the current packaged release and the two before it. Moving the definitions to GitHub addresses is PLAN.md X-19. CI downloads are digest verified before publication.

The workflow publishes signed repository and definition archives, the Chocolatey `.nupkg`, and refreshed SHA256SUMS to the existing release. Website deployment verifies the repository archive digest and the pinned signing key before exposing the repositories. It does not hold the private signing key. Partial releases keep the last complete package feed live; website deployment also retains CLI downloads for two previous packaged versions. It copies neither the Chocolatey `.nupkg` nor any installer: the Downloads page links to those on the release. The definitions archive stays at `/packages/downloads/vVERSION/` beside `version.json`, which must name its version and digest, because the tap reads both there. The tap workflow checks for definitions every six hours, verifies the archive digest, and updates only the two eSemnBun package definitions. Manual tap workflow dispatch also exercises Homebrew install/test.

Windows packaging now emits a standalone Native AOT ZIP for future releases. The initial 0.2.6 ZIP contains the exact `bin/esemnbun.exe` from the verified 1.2.206.0 MSIX, plus LICENSE and usage notes. It installs no GUI, certificate, service or PIN configuration.

## Signing-key custody

Public fingerprint: `F8075499A4B311BA30E53156E5622B86C8280D0B`.

The dedicated package key is in the existing repository's `PACKAGE_SIGNING_KEY` Actions secret. The owner keeps the private backup and revocation certificate outside Git. The public key is committed here and served by the website. Its expiry is November 2028. Rotation requires a reviewed public-key/fingerprint update in the workflow and client instructions; never disable signature checks to work around expiry. APT metadata expires after 90 days and is refreshed weekly.

The RPMs in the repository are signed copies of upstream release RPMs, so their hashes differ from the original unsigned RPM assets. Existing release artifacts remain unchanged. The repository archive and its current digest are recorded by GitHub; installed clients additionally check signed APT/RPM metadata.
