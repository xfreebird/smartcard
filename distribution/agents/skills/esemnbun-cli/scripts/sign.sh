#!/usr/bin/env bash
# Sign one PDF with esemnbun. The person types the PIN in a window of this computer.
# The program that started this script never receives the PIN.
{ set +x; } 2>/dev/null
set -u
unset MSIGN_PIN

fail() { printf 'sign.sh: %s\n' "$1" >&2; exit "${2:-12}"; }

certificate='' input='' output='' token='' reader='' stamp=''
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || fail "missing value after $1"
  case $1 in
    --certificate) certificate=$2 ;;
    --in) input=$2 ;;
    --out) output=$2 ;;
    --token) token=$2 ;;
    --reader) reader=$2 ;;
    --stamp) stamp=$2 ;;
    *) fail "unknown option $1" ;;
  esac
  shift 2
done

[[ $certificate =~ ^[0-9A-Fa-f]{64}$ ]] || fail 'give the full SHA-256 fingerprint with --certificate'
[ -f "$input" ] || fail 'the input file does not exist'
[ -n "$output" ] || fail 'give a new file name with --out'
[ ! -e "$output" ] && [ ! -L "$output" ] || fail 'the output file already exists'
[ -d "$(dirname -- "$output")" ] || fail 'the output folder does not exist'
case $input$output in *[[:cntrl:]]*) fail 'a file name contains a control character' ;; esac
# A path must never look like an option of the command.
case $input in /*) ;; *) input=$PWD/$input ;; esac
case $output in /*) ;; *) output=$PWD/$output ;; esac
command -v esemnbun >/dev/null || fail 'esemnbun is not installed'

device=()
case $token in
  '') ;;
  epass2003|safenet) [ -n "$reader" ] || fail 'a USB token needs --reader'; device+=("--$token") ;;
  *) fail 'use --token epass2003 or --token safenet' ;;
esac
[ -z "$reader" ] || device+=(--reader "$reader")
options=()
[ -z "$stamp" ] || options+=(--stamp "$stamp")

if command -v osascript >/dev/null && [ "$(uname)" = Darwin ]; then window=osascript
elif [ -z "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then window=''
elif command -v zenity >/dev/null; then window=zenity
elif command -v kdialog >/dev/null; then window=kdialog
else window=''; fi
[ -n "$window" ] || fail 'no window can be shown here; run esemnbun sign in your own terminal' 11

sum() { if command -v sha256sum >/dev/null; then sha256sum -- "$1"; else shasum -a 256 -- "$1"; fi | cut -d' ' -f1; }

# What the person sees is what gets signed, even if the original changes while the window is open.
private=$(mktemp -d) || fail 'no temporary folder'
trap 'rm -rf -- "$private"' EXIT
copy=$private/document.pdf
cp -- "$input" "$copy" || fail 'the input file cannot be read'
digest=$(sum "$copy")

identity=$(esemnbun cert ${device[@]+"${device[@]}"} </dev/null) || exit $?
holder=$(printf '%s\n' "$identity" | awk -v wanted="$certificate" '
  /^Holder:/ { sub(/^Holder: */, ""); name = $0 }
  /^SHA-256:/ { sub(/^SHA-256: */, ""); if (tolower($0) == tolower(wanted)) { print name; exit } }')
[ -n "$holder" ] || fail 'the connected device does not have this certificate'

message="A program on this computer asks for your signature.

File: $input
SHA-256: $digest
Certificate: $holder
New file: $output
Visible stamp: ${stamp:-none}

Enter the PIN only if you asked for this. A wrong PIN costs an attempt."

case $window in
  osascript)
    pin=$(osascript - "$message" 2>/dev/null <<'APPLESCRIPT'
on run argv
  activate
  set answer to display dialog (item 1 of argv) with title "eSemnBun" default answer "" with hidden answer buttons {"Cancel", "Sign"} default button "Cancel" cancel button "Cancel" with icon caution giving up after 300
  if gave up of answer then error number -128
  return text returned of answer
end run
APPLESCRIPT
    ) || fail 'declined' 10 ;;
  *)
    # Both programs read simple markup in their text.
    # sed, because Bash 5.2 and older ones treat & in a ${…//…} replacement differently.
    message=$(printf '%s' "$message" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')
    if [ "$window" = zenity ]; then
      pin=$(zenity --forms --title=eSemnBun --text="$message" --add-password=PIN --ok-label=Sign --timeout=300 2>/dev/null)
    else
      pin=$(kdialog --title eSemnBun --password "${message//$'\n'/<br>}" 2>/dev/null)
    fi || fail 'declined' 10 ;;
esac
[ -n "$pin" ] || fail 'no PIN was entered' 10

# printf is part of the shell, so the PIN is in no argument list.
printf '%s\n' "$pin" | esemnbun sign "$copy" "$output" ${device[@]+"${device[@]}"} \
  --signing-certificate "$certificate" ${options[@]+"${options[@]}"} --pin-stdin
code=${PIPESTATUS[1]}
unset pin
[ "$code" -eq 0 ] || exit "$code"
printf 'Signed: %s\nSHA-256: %s\n' "$output" "$(sum "$output")"
