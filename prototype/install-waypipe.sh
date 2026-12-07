#!/usr/bin/env bash
# Installs waypipe from the official Arch repos. It carries a VM's browser
# window onto this desktop. Remove later with: sudo pacman -Rns waypipe
set -euo pipefail
echo "This installs waypipe from the official Arch repos with pacman."
sudo pacman -S --needed waypipe
echo; pacman -Q waypipe
echo "Done. You can close this tab."
