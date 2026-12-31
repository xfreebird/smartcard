---
name: usb-bluetooth-adapter
description: Hand the USB Bluetooth adapter on the MacBook Air (TP-Link UB500) to the Windows or Fedora test VM, for tests of the phone as the card; why a plain attach fails, how the firmware gets loaded, what each guest needs
type: procedure
updated: 2026-12-30
---

# USB Bluetooth adapter in a test VM

Machine-specific: the MacBook Air, QEMU 11.1 from Homebrew with libusb 1.0.30, a TP-Link UB500 (Realtek RTL8761B,
USB `2357:0604`). Verified with the owner's iPhone: on 2026-12-18 pairing and one signed PDF from the Windows app
(after the app fix WIN-15) in the Windows VM; on 2026-12-19 the connection and an MPass sign-in from the GNOME app
in the Fedora VM (after LNX-18, and with the Bluetooth service setting below).

## Commands (on the Air, no root)

```bash
vm-usb attach windows 2357:0604 bt     # or: fedora. Detaches it from wherever it is attached under that id first
vm-usb detach windows 2357:0604 bt     # give it back to the Mac; needed before attaching it to the other VM
bt-firmware scan                       # adapter on the Mac: firmware state and advertisements heard in 6 s
```

Repeat `vm-usb attach` after every detach, replug of the adapter, Mac restart or VM start. Both VMs must run as the
normal user (started without `--reader`); a VM started as root needs the same steps under sudo, not scripted.
Files: `scripts/vm-usb`, `scripts/usb-configure.c`, `scripts/bt-firmware`, `scripts/rtlbt.py`. The firmware is not
kept in the repository: put `rtl8761bu_fw.bin` and `rtl8761bu_config.bin` of
[linux-firmware](https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/tree/rtl_bt) into
`rtl_bt/` beside the scripts. Installed copies live in `~/VMs/bin`, with pyusb in `~/VMs/bin/pylib`
(`python3 -m pip install --target ~/VMs/bin/pylib pyusb`) and `usb-configure` built as its first comment says.

## Why a plain `device_add usb-host` is not enough

1. **Nobody configures the adapter.** macOS has no driver for it and leaves it unconfigured. QEMU's usb-host skips
   SET_CONFIGURATION for a device with a single configuration, and libusb reads a device's configuration only when
   the device arrives, so QEMU never claims an interface. Symptom: Windows shows "Generic Bluetooth Adapter" with
   Code 10; `qemu.log` says `libusb_set_interface_alt_setting: -5 [NOT_FOUND]`. `vm-usb` waits until the device can
   be opened, pauses the VM for about two seconds (SIGSTOP, with a watchdog and a trap that always resumes it),
   lets `usb-configure` re-enumerate and configure the adapter, resumes the VM and attaches. QEMU then sees the
   device arrive configured. Root does not help; a QEMU restart alone does not either.
2. **The adapter hears nothing without its firmware.** In its factory state the RTL8761B answers every command and
   reports the radio as on, yet receives no LE advertisement at all (checked on the Mac directly). Windows' generic
   driver loads no firmware, and Windows Update offered no ARM64 driver. `bt-firmware` loads `rtl8761bu_fw.bin`
   over HCI from the Mac, the way Linux's btrtl does; `vm-usb` runs it for this adapter. The firmware survives the
   re-enumeration and stays until the adapter loses power. Loading twice does nothing.
3. `usb-configure` must not call `libusb_exit`: after a re-enumeration it can wait for ever on macOS.

## In the guests

* **Windows 11 ARM64**: inbox driver, `bthserv` starts by itself. Listening test: `C:\Users\user\blescan`
  (`$env:DOTNET_ROOT='C:\Users\user\dotnet-ci-arm64'; blescan\bin\Release\net10.0-windows10.0.19041.0\blescan.exe 10`)
  prints the devices heard and whether eSemnBun's service is advertised; add `connect` to read the phone's
  services. PowerShell 5 cannot subscribe to WinRT events, hence the small program.
* **Fedora**: the cloud image has no Bluetooth kernel modules. Once: `sudo dnf install kernel-modules-$(uname -r)`
  (the `fedora` repo still had the running kernel's version), then `sudo modprobe btusb`. Linux drops the firmware
  loaded on the Mac and loads its own copy (`realtek-firmware`), so `bt-firmware` is not needed for Fedora, and
  does no harm. `bluetoothctl show` must say `Powered: yes`; `bluetoothctl --timeout 6 scan le` then lists devices.
* **Fedora with an iPhone** (PLAN.md LNX-19), eSemnBun 0.2.27 and older: on connect, BlueZ's battery plugin reads the iPhone's battery
  level, the iPhone asks for a Bluetooth pairing, and nobody can confirm it. The app shows the connection code and
  the connection then drops; the journal says `No agent available for request type 2`. Newer builds open their own link
  and do not need this. For the old ones the VM's Bluetooth service runs without that plugin: `/etc/systemd/system/bluetooth.service.d/10-esemnbun-phone-test.conf`
  with `[Service]`, an empty `ExecStart=` and `ExecStart=/usr/libexec/bluetooth/bluetoothd -P battery,midi`, then
  `sudo systemctl daemon-reload && sudo systemctl restart bluetooth`. With it a trace shows no pairing request.
  An iPhone confirmed the app's own fix with a stock service on 2026-12-30, so the file is switched off (renamed to `.conf.off`); rename it back only to run an old build. An Android phone offers no battery service and should not need it (not tried).
* **Fedora, the keyring:** the GNOME app keeps the phone connection's keys in the keyring. The VM's login keyring
  was locked with a password nobody had; it was moved to `~/login.keyring.locked-2026-10-27.bak` and a new default
  keyring was made on 2026-12-19. After the keyring service restarts, restart the app too: until then it says
  "The code could not be created on this computer".
* **Fedora's OpenSSL refuses SHA-1 in a signature check.** Builds before LNX-18 (0.2.19 and older) fail an MPass
  sign-in with the phone as the card with "Signing on the phone failed" although the phone signed.
* The guests' clocks drift by hours or days while the Air sleeps. Set them before a signing test:
  Windows `Set-Date`, Fedora `sudo date -u -s <UTC time>`.
* A Debug build of the GNOME app started outside demo mode runs the update check and opens the downloads page in
  Firefox in front of the app.

## Limits

The adapter belongs to one VM at a time. While a VM has it the Mac's own Bluetooth is unaffected (the Mac never
used this adapter). Classic Bluetooth audio was not tried; only LE scanning and GATT.
