---
lat:
  mode: how-to
---

# Collect Raspberry Pi hardware reports

Use [[scripts/hardware-inventory.sh]] to compare capacity before [[raspberry-pi-provisioning#Getting a Raspberry Pi ready to serve Sway|provisioning a Pi]]. Each report records one sample of memory, load and storage usage.

1. Verify the SSH host keys independently and configure noninteractive login for each account. The script uses Bash on the Pi and requires no sudo.
2. From the repository root, run `scripts/hardware-inventory.sh user@board-a user@board-b` with your own SSH aliases. For repeat runs, save one such target per line in `tmp/hardware/targets` and run `./hardware-inventory.sh` from `scripts/`.
3. Read `tmp/hardware/<alias>.txt` for each successful target. Check the kernel and package architectures separately against the ARM64 build in [[config/deploy.yml]]. Temperature, throttling and Docker client version depend on the installed tools.
4. Check the timestamp before using a report. A failed connection leaves the previous report intact and the script exits nonzero after trying the remaining targets. Git ignores the reports and target list. Recreate them after clearing the temporary directory.
