# Windows installer: investigation, options and recommendation

Status: **Windows is NOT release-ready.** It becomes release-ready only after the Windows 11 acceptance test
(`PHYSICAL_ACCEPTANCE.md`, section F) passes on a physical PC with the signed release build.

## The fault
The NSIS installer built by electron-builder 25.1.8 (NSIS 3.0.4.1, built 2018) exits with `-1073741819` (access violation,
0xC0000005) on its first run on some fresh Windows Server 2025 runners. The Application Error event names `System.dll`
(the NSIS `System` plug-in) at offset `0x1581`. Defender was off and logged nothing. A later run of the same file
succeeds. I could not find the trigger inside NSIS or the runner image. I have not tried to read NSIS source or
debug the crash dump, so there is no code-level root cause yet; the tests below locate the fault in the old NSIS stub,
not in QRquick.

## Measured (workflow `windows-installer-options.yml`, one fresh runner per sample, first silent install)
| Variant | Runs on commit 77f5430 and later | First install crashed |
|---|---|---|
| NSIS 3.0.4.1 (what electron-builder ships) | 48 | **20 (42%)** |
| NSIS 3.11 swapped in | 24 | 0 |
| MSI (electron-builder, WiX) | 48 | 0 |

Runs: 46001816330, 46002549823, 46119376435, 46119942558, 46120492202, 46120498559 (the NSIS 3.11 variant failed to build in
the first three for reasons of my own test script, so it only has the last three). Statistical note: 0 of 24 against a 42%
rate is very unlikely by chance, but it is CI evidence on one Windows image, not proof on customer PCs.

## Options
| Option | For | Against |
|---|---|---|
| **A. Keep NSIS 3.0.4.1 + signature-specific retry** | Already works in CI | Retries hide a real crash. A customer installing by double-click gets the crash and no retry. **Mitigation only, not for release.** |
| **B. NSIS 3.11 (`nsis.customNsisBinary`, pinned URL + checksum)** | Same wizard as today (choose folder). 0 of 24 crashes | electron-builder 25.1.8 does not officially support it. Needs `warningsAsErrors=false` because 3.11 reports missing translations for languages we do not ship. We would carry a third-party binary and its supply chain. Still a custom installer stub. Needs the full lifecycle (install, launch, upgrade, uninstall) test |
| **C. MSI (Windows Installer)** | Runs on the operating system's own installer engine, no custom stub. 0 of 48. Standard for IT and Group Policy. Installed, launched (smoke test) and uninstalled in the repeated runs | One-click, per-user install only (no folder choice). Not supported by `electron-updater` (we do not use auto-update today). Needs the WiX download in CI |
| **D. Code signing** | Needed regardless: removes the "unknown publisher" warning and builds SmartScreen reputation | Does **not** fix the crash. It is an access violation, not a trust block |

## Recommendation
**Ship a signed MSI as the primary Windows installer (C + D).** It removes the third-party installer code from the
failure path, it has the best measured record, and its trade-offs (no folder choice, no auto-update) do not matter for
this product today. Treat NSIS 3.11 (B) as an optional second download only after it passes the same lifecycle tests.
Retire NSIS 3.0.4.1 for releases. Keep the retry in CI only so the NSIS test build stays green while it exists.

The desktop workflow now builds the MSI beside the NSIS setup and, for every build, installs it silently, runs the
packaged-app smoke test against the installed copy and uninstalls it.

## What still needs a person
1. A Windows code-signing certificate (owner buys it; see `RELEASE.md`). Prefer one that works with `signtool` for MSI.
2. The Windows 11 physical acceptance test with the **signed** MSI.
3. Decide whether the NSIS setup is shipped at all (recommended: no).

## Release decision and gates (2026-11-29)

**Primary target: the signed MSI.** `desktop-owner-app.yml` builds it on every run and, for a release (`release=true`), ships
the MSI alone. **NSIS 3.11 is an optional alternative**, shipped only when `include_nsis` is ticked, and only because it has
now passed the same lifecycle gate. NSIS 3.0.4.1 (the stub bundled with electron-builder 25) is retired from release.

Lifecycle gate (`windows-installer-lifecycle.yml`, run 46256841463): on three fresh runners per variant, install 1.0.1, install
1.0.2 over it, check there is exactly one installed entry at 1.0.2 and that user data in `%APPDATA%\QRquick` survived, then
uninstall and check the program and the entry are gone. **MSI 3 of 3 passed; NSIS 3.11 3 of 3 passed.**

**Windows is not release-ready.** Still required before anyone calls it so: (1) a code-signing certificate and a signed MSI that
passes the signature check in the workflow, and (2) the physical Windows 11 acceptance test with that signed MSI
(`PHYSICAL_ACCEPTANCE.md` section F). CI runners are not the user's hardware, and an unsigned MSI shows a SmartScreen warning.


## Update 2026-12-10: re-measurement, failure signature and what was changed

**The failed push run.** Run 48302182125 (commit 65b75e4, runner image `windows-2025-vs2026` 20261129.326.1): the NSIS 3.0.4.1 setup crashed
on all five attempts, 15 seconds apart, on the same virtual machine, each time with exit `-1073741819`, faulting module `System.dll`
(timestamp 0x5c157efa, December 2018), exception `0xc0000005`, fault offset `0x1581`. The manual re-run of the same commit (48303614518) was
on a different virtual machine and passed on attempt 1. Reading: the fault depends on the machine, not on the installer file or on timing,
so retrying on the same machine can fail every time. The retry in `desktop-owner-app.yml` stays (it often helps: a later push run needed 3
attempts after 2 known crashes) but it is a mitigation for a retired installer, not a cure, and a red run from this signature is a known fault, not a QRquick regression.

**Fresh measurement** (`windows-installer-options.yml`, run 48489870260, one fresh runner per sample, image `windows-latest` as of 2026-12-10):

| Variant | Samples | First silent install crashed |
|---|---|---|
| NSIS 3.0.4.1 (shipped by electron-builder) | 8 | **4 (50%)**, all with the same System.dll offset 0x1581 |
| NSIS 3.11 | 8 | 0 |
| MSI | 8 | 0 |

Cumulative with the 2026-11 runs: NSIS 3.0.4.1 24 of 56; NSIS 3.11 0 of 32; MSI 0 of 56.

**Root cause.** Not found at code level: the fault is inside the 2018 `System` plug-in of the NSIS 3.0.4.1 stub and appears only on some machines.
I did not debug a crash dump. Replacing the stub (3.11) removes it in every sample so far; the MSI never uses it.

**What I changed:** (1) the NSIS 3.11 archive used by `windows-installer-lifecycle.yml` is now pinned to SHA-256
`C7D27F780DDB6CFFB4730138CD1591E841F4B7EDB155856901CDF5F214394FA1` (the archive that passed run 48302347525) and the job fails on any other bytes;
(2) repeated lifecycle runs on the final candidate (see `FINAL_HANDOVER.md`). **Not changed, deliberately:** the NSIS 3.0.4.1 test step still fails when
all five attempts crash. Making it pass or non-blocking would hide a real fault. The MSI install, smoke test and uninstall remain the hard Windows gate. Recommendation: ship the signed MSI only (`OWNER_DECISIONS.md` E5).
