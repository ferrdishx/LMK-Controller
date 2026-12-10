# LMK Controller 1.5.0

LMK Controller manages memory profiles for Android devices with Classic LMK or LMKD. It includes a local WebUI for live RAM, ZRAM and memory pressure readings. The module supports KernelSU and Magisk. WebUI actions require a compatible root command bridge in the module manager.

## Installation

Download the 1.5.0 ZIP from [Releases](https://github.com/ferrdishx/LMK-Controller/releases/tag/v1.5.0), install it in your module manager and reboot. On an update, your saved profile and the original system snapshot are preserved. On a first installation, Balanced is selected.

The installer captures original settings in `/data/adb/lmk_controller/original_state.conf`. The boot service applies the saved profile after Android starts. The native module card reports the saved profile, detected backend, swappiness and active ZRAM algorithm. If your module manager caches its list, reopen it to see the latest values.

## Profiles

| WebUI | Saved mode | Intended behavior |
| --- | --- | --- |
| Performance | `gamer` | Prioritizes the foreground app. Background apps may reload sooner. |
| Balanced | `stable` | A middle ground for everyday use. |
| Multitasking | `normal` | Aims to retain more cached apps, depending on available memory. |

Kernel and RAM tier determine the actual LMKD thresholds. ZRAM compression on an active swap device cannot always be changed without resetting it, so the module keeps the existing algorithm when necessary. A profile does not guarantee a particular frame rate or app retention.

## WebUI

Overview lets you choose a profile and see RAM, ZRAM and swappiness. Insights shows memory pressure, compression, LMKD values, recent kills, service logs and a snapshot comparison. Tools manages the protected app list and restores the original settings. The interface includes light and dark themes and honors reduced motion settings. All assets are local.

Protected apps receive `oom_score_adj` of `-1000` when a matching process is found. This may increase memory pressure. Removing an app from the list does not immediately reset a process that is already running.

## Restore

The Restore button attempts to restore the initial LMK, LMKD, VM and ZRAM settings, removes the saved boot profile and stops the module monitors. It requires the original snapshot. Uninstall also invokes the restore action. Some vendor LMKD services may cache properties and need a restart before behavior changes.

## Changes in 1.5.0

- Rebuilt the WebUI with responsive cards, local icons, themes and motion.
- Added RAM and ZRAM readbacks, PSI and LMKD diagnostics, logs and snapshot comparison.
- Preserved profiles across updates and unified profile application at boot and in the WebUI.
- Added a live summary to the native module card through its description.
- Added restoration from an installation snapshot and removed conflicting legacy boot overrides.

The module was tested on a Galaxy S9 with KernelSU. Android kernels and vendor LMKD implementations differ, so review live readbacks after changing a profile.
