#!/bin/bash
set -euo pipefail
app=/Applications/Sleeve.app
exe=Contents/MacOS/Sleeve
identifier=io.github.avsak.sleeve

verify_bundle() {
    [[ -d "$1" && ! -L "$1" && -x "$1/$exe" ]]
    [[ "$(plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist")" == "$identifier" ]]
    codesign --verify --deep --strict "$1"
}

verify_bundle Sleeve.app
if [[ -e "$app" || -L "$app" ]]; then verify_bundle "$app"; fi
stage=$(mktemp -d /Applications/.sleeve-install.XXXXXX)
ditto Sleeve.app "$stage/Sleeve.app"
verify_bundle "$stage/Sleeve.app"
cmp "Sleeve.app/$exe" "$stage/Sleeve.app/$exe"
backup=$(mktemp -d "$PWD/.build/sleeve-backup.XXXXXX")
if [[ -d "$app" ]]; then
    ditto "$app" "$backup/Sleeve.app"
    verify_bundle "$backup/Sleeve.app"
    echo "Backup: $backup/Sleeve.app"
fi
osascript -l JavaScript <<'JXA'
ObjC.import('AppKit')
const apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier('io.github.avsak.sleeve')
for (let i = 0; i < apps.count; i++) {
    const app = apps.objectAtIndex(i)
    app.terminate
    for (let j = 0; j < 50 && !app.isTerminated; j++) delay(0.1)
    if (!app.isTerminated) throw Error('Sleeve did not quit')
}
JXA
if [[ -d "$app" ]]; then mv "$app" "$stage/previous"; fi
restore_sleeve() {
    if [[ -d "$app" ]]; then mv "$app" "$stage/failed"; fi
    if [[ -d "$stage/previous" ]]; then mv "$stage/previous" "$app"; open "$app"; fi
}
trap restore_sleeve ERR
mv "$stage/Sleeve.app" "$app"
verify_bundle "$app"
cmp "Sleeve.app/$exe" "$app/$exe"
open "$app"
sleep 2
ps -axo pid,comm | grep -E '^[[:space:]]*[0-9]+ /Applications/Sleeve.app/Contents/MacOS/Sleeve$'
trap - ERR
if [[ -d "$stage/previous" ]]; then mv "$stage/previous" "$backup/original"; fi
rmdir "$stage"
