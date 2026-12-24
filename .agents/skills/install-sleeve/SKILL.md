---
name: install-sleeve
description: Install, update and relaunch the local Sleeve macOS app in /Applications when the user asks to install Sleeve, including «установи приложение» or «обнови Sleeve».
---

Run from the Sleeve repository root. Build with `./build.sh` unless the current sources were already built successfully. For an explicit local install request, run `bash .agents/skills/install-sleeve/scripts/install.sh` with access to /Applications and the desktop session.

The script checks the bundle, asks the running copy to quit normally, backs it up, installs the staged build, and verifies the launched executable. If quitting fails, leave the running copy intact. Report the installed path, launch status and backup location. Leave user history and login preferences untouched.
