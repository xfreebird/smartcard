#!/usr/bin/env python3
"""Establish a healthy launcher before installing the app on a fresh CI emulator."""
import argparse
import json
import re
import subprocess
import time
import xml.etree.ElementTree as ET
from pathlib import Path


def inspect_hierarchy(xml):
    nodes = list(ET.fromstring(xml).iter('node'))
    system_errors = {"System UI isn't responding": "system-ui", "Process system isn't responding": "system-process"}
    system_error = next((system_errors[node.get('text')] for node in nodes if node.get('text') in system_errors), None)
    # On the API 36 AOSP image Quickstep is the home launcher. Only accept the
    # Android system dialog, never an app view containing a similar message.
    if any(node.get('package') == 'android' and node.get('resource-id') == 'android:id/alertTitle'
           and node.get('text') == "Quickstep isn't responding" for node in nodes):
        system_error = 'quickstep'
    if system_error:
        wait = next((node for node in nodes if node.get('resource-id') == 'android:id/aerr_wait'
                     and (system_error != 'quickstep' or node.get('package') == 'android')), None)
        if wait is None:
            raise RuntimeError('Android framework boot dialog has no native Wait action')
        bounds = re.fullmatch(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', wait.get('bounds', ''))
        if bounds is None:
            raise RuntimeError('Android framework Wait action has no usable bounds')
        left, top, right, bottom = map(int, bounds.groups())
        return system_error, ((left + right) // 2, (top + bottom) // 2)
    # An unrelated ANR or permission dialog must never be dismissed by this setup step.
    if any(node.get('resource-id', '').startswith('android:id/aerr_') for node in nodes):
        raise RuntimeError('Unexpected application error before test installation')
    launcher = any(node.get('package') in ('com.android.launcher3', 'com.google.android.apps.nexuslauncher')
                   for node in nodes)
    return ('ready' if launcher else 'waiting'), None


def prepare(serial, output, adb='adb'):
    if not serial.startswith('emulator-'):
        raise ValueError('A dedicated emulator is required')
    output.mkdir(parents=True, exist_ok=False)
    def command(*args):
        return subprocess.check_output([adb, '-s', serial, *args], timeout=20)
    command('shell', 'wm', 'dismiss-keyguard')
    # A fresh image launches Home itself. Injecting a key before the launcher
    # has a focused window can cause an input dispatch timeout.
    deadline = time.monotonic() + 90
    recovered_at = None
    recovered_state = None
    stable = 0
    dump_failures = 0
    events = []
    try:
        while time.monotonic() < deadline:
            # A failed dump must not leave a previous healthy hierarchy to reuse.
            command('shell', 'rm', '-f', '/sdcard/ci-boot.xml')
            try:
                command('shell', 'uiautomator', 'dump', '/sdcard/ci-boot.xml')
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
                # Cold boot may report completion before UiAutomation can connect.
                # No app is installed yet; a failed dump is never a healthy observation.
                dump_failures += 1
                stable = 0
                events.append('waiting-accessibility-command')
                (output / f'dump-error-{len(events):02d}.txt').write_text(str(error))
                if dump_failures >= 3:
                    raise RuntimeError('Accessibility dump failed repeatedly before app installation') from error
                time.sleep(2)
                continue
            xml = command('exec-out', 'cat', '/sdcard/ci-boot.xml').decode()
            (output / f'hierarchy-{len(events):02d}.xml').write_text(xml)
            try:
                state, point = inspect_hierarchy(xml)
            except ET.ParseError:
                # Boot completion precedes the first accessible window on cold images.
                state, point = 'waiting-accessibility', None
            events.append(state)
            if state in ('system-ui', 'system-process', 'quickstep'):
                if recovered_at is None:
                    (output / 'boot-dialog.png').write_bytes(command('exec-out', 'screencap', '-p'))
                    command('shell', 'input', 'tap', str(point[0]), str(point[1]))
                    recovered_at = time.monotonic()
                    recovered_state = state
                    stable = 0
                    command('shell', 'wm', 'dismiss-keyguard')
                    print('Acknowledged one Android framework cold-boot dialog before app installation.', flush=True)
                elif state != recovered_state or stable or time.monotonic() - recovered_at > 15:
                    raise RuntimeError('Android framework did not recover; application tests were not started')
            elif state == 'ready':
                stable += 1
                if stable == 3:
                    print('Launcher remained healthy across three readiness checks.', flush=True)
                    return
            else:
                stable = 0
            time.sleep(2)
        raise RuntimeError('Emulator launcher did not become ready; application tests were not started')
    finally:
        (output / 'readiness.json').write_text(json.dumps({'states': events, 'bootDialogAcknowledged': recovered_at is not None}, indent=2))
        try:
            (output / 'boot-logcat.txt').write_bytes(command('logcat', '-d'))
        except (OSError, subprocess.SubprocessError) as error:
            (output / 'diagnostic-error.txt').write_text(str(error))


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('serial')
    parser.add_argument('output', type=Path)
    arguments = parser.parse_args()
    prepare(arguments.serial, arguments.output)
