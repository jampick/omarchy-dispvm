#!/usr/bin/env bash
# Installs the micro VM runtime for podman from the Arch repos (packages: krun, libkrun).
# Nothing else is changed. Remove later with: sudo pacman -Rns krun libkrun
set -euo pipefail
echo "This installs krun and libkrun from the official Arch repos with pacman."
sudo pacman -S --needed krun
echo; pacman -Q krun libkrun
echo "Done. You can close this tab."
