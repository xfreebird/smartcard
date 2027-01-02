#!/usr/bin/env bash
# Install from the built package repositories the way a person does, on this machine's architecture.
#   verify-repositories.sh <packages directory> [rpm|apt|all]
#
#   rpm   On a clean Fedora in a container: the published esemnbun.repo with its address pointed at the
#         directory, package and repository signatures checked, dnf resolving every dependency of the
#         desktop app and of the CLI against Fedora's own repositories. Then the CLI runs and every
#         library of the desktop app is found.
#   apt   On this Ubuntu (a CI runner: it changes the system): the CLI is installed from the signed
#         repository and runs; the desktop app's dependencies are resolved without installing them.
#
# Nothing here reads a card, asks for a PIN or starts the bridge.
#   CONTAINER_ENGINE   docker (default) or podman
#   FEDORA_IMAGE       default registry.fedoraproject.org/fedora:latest
set -euo pipefail
packages="$(cd "$1" && pwd)"
what="${2:-all}"
engine="${CONTAINER_ENGINE:-docker}"
image="${FEDORA_IMAGE:-registry.fedoraproject.org/fedora:latest}"
case "$(uname -m)" in
  x86_64) rpm_architecture=x86_64; deb_architecture=amd64 ;;
  aarch64|arm64) rpm_architecture=aarch64; deb_architecture=arm64 ;;
  *) echo "Unsupported architecture $(uname -m)" >&2; exit 1 ;;
esac

verify_rpm() {
  test -s "$packages/rpm/$rpm_architecture/repodata/repomd.xml" || {
    echo "The repository has no $rpm_architecture packages." >&2; exit 1; }
  # label=disable: the directory is read through a bind mount on hosts with SELinux as well.
  "$engine" run --rm --security-opt label=disable -v "$packages":/packages:ro "$image" bash -euc '
    sed -e "s|https://esemnbun.md/packages|file:///packages|" /packages/esemnbun.repo > /etc/yum.repos.d/esemnbun.repo
    grep -q "^gpgcheck=1$" /etc/yum.repos.d/esemnbun.repo
    grep -q "^repo_gpgcheck=1$" /etc/yum.repos.d/esemnbun.repo
    dnf install -y esemnbun esemnbun-cli
    rpm -q esemnbun esemnbun-cli
    # Both packages came from this repository, not from a package of the same name elsewhere.
    test "$(dnf repoquery --installed --qf "%{from_repo}\n" esemnbun esemnbun-cli | sort -u)" = esemnbun
    esemnbun --version
    test -x /usr/bin/esemnbun-gnome
    if ldd /usr/bin/esemnbun-gnome /usr/bin/esemnbun | grep "not found"; then exit 1; fi
    # The JPEG 2000 decoder is loaded by name when a card photo is read, so ldd does not list it.
    test -e /usr/lib64/libopenjp2.so.7
    test -s /usr/share/applications/md.moldsign.MoldSign.desktop
  '
}

verify_apt() {
  sudo install -m 644 "$packages/signing-key.gpg" /usr/share/keyrings/esemnbun.gpg
  echo "deb [arch=$deb_architecture signed-by=/usr/share/keyrings/esemnbun.gpg] file:$packages/apt stable main" |
    sudo tee /etc/apt/sources.list.d/esemnbun.list
  sudo apt-get update
  sudo apt-get install -y esemnbun-cli
  esemnbun --version
  test ! -e /usr/bin/esemnbun-mcp
  # The desktop app: its dependencies must resolve on this Ubuntu. A runner needs no desktop installed.
  # The whole plan is read first: grep -q would close the pipe early and fail the pipeline.
  plan="$(apt-get install --simulate esemnbun)"
  grep -q '^Inst esemnbun ' <<<"$plan"
}

case "$what" in
  rpm) verify_rpm ;;
  apt) verify_apt ;;
  all) verify_apt; verify_rpm ;;
  *) echo "Use rpm, apt or all." >&2; exit 1 ;;
esac
echo "Verified the $what installation for $rpm_architecture."
