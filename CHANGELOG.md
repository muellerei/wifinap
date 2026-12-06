# Changelog

All notable changes to wifinap are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project follows [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- `wifinap status` shows the last sleep of three hours or more: start, end, length, the number of wakes and how many were unusual, then one `unusual wake:` line for each (at most five). The three usual kinds are the hourly wake from the Always-On Processor (`spu_queue_overflow_ep40`), `Maintenance`, and the wake that closing the lid of a sleeping Mac causes. A full wake (`Notification`) always counts as unusual. A sleep the service did not see completely is marked `incomplete`, and `wakes: 200+` appears past the cap of 200. The service keeps the record in `sleep.json` next to `state.json`; `wifinap uninstall` removes it. The record never delays switching: it is written on its own queue. The log gets one `notice` line per unusual wake (at most three per sleep) and `sleep record dropped: <reason>` when an open sleep cannot be trusted after a restart of the service.
- A wake with the lid closed that ends no sleep and is none of the known kinds writes the notice `wake with the lid closed did not end the sleep: <type> (<reason>)`, once per sleep. Waking the Mac with an external keyboard or mouse in clamshell mode has not been tried; if the sleep stays open after that, the line shows what macOS reported.
- Install with Homebrew: `brew install muellerei/tap/wifinap`, then `wifinap install`. The formula builds from the release source.
- A limit: tools that keep a closed Mac awake without an external display (`pmset disablesleep 1`) lose the network with wifinap; the limits name `wifinap pause` as the way out.
- `docs/testing.md`: how to see which program switched Wi-Fi (`/usr/bin/log show` on the `airportd` power requests), checked on macOS 15.7.3 only.
- `docs/status.md`: what to do when Wi-Fi or Bluetooth stay off after the lid opens.
- `docs/night-wakes.md`: a table of the wake reasons seen on the test Mac, how far back `pmset -g log` reached there (about seven days), and a report from another Mac (a wake loop with reason `wifibt ... centauri` on macOS 27) with a command to count it. Not measured on the test Mac.
- A pull request form with a few short questions: what changes and why, which Mac and macOS, and what could not be checked.
- Two limits: a second tool that switches Wi-Fi or Bluetooth acts on the same radios (what happens with both is not measured), and wifinap switches only the first Wi-Fi interface CoreWLAN reports (a second one, such as a USB adapter, is left alone and has not been tried).
- `wifinap --version` prints the version, and `wifinap status` starts with a `version:` line. The version is read from the program itself, and a test keeps it equal to the newest release in this changelog.
- The bug form asks for the wifinap version and for how it was installed (Homebrew, `make install` from source, other). Both are optional.
- A test that the README command table and the help text name every command the program knows.

### Changed

- Each release now carries its own source archive (`wifinap-X.tar.gz`) as a release asset, and the release notes end with its SHA-256. The Homebrew formula builds from that archive, so its hash stays fixed. Pushing a tag `v*` creates the release; the maintainer steps are in `docs/releasing.md`.
- CI stops a job after 20 minutes, cancels an older run when a newer push arrives on the same ref, lints the `Info.plist`, checks the signature with `codesign --verify --strict`, and builds the release with warnings as errors. `make build` keeps warnings as warnings, so a newer Swift cannot break an install from source.
- The limit "Slow Bluetooth" now says when the first Bluetooth access is slow: after installing a new build (measured about 6 seconds), not after every start (a restart of the same build took 12 ms). It also names the two log lines at that start that look like errors and are harmless.
- The README comparison now says when a sleep script's wake hook runs: not in a dark wake, but in a full wake with the lid closed (for example from a notification), where it switches everything on.
- Dependabot checks the GitHub Actions weekly and proposes a new version only after it has been out for seven days.

### Fixed

- The `log show` commands in the README, `docs/testing.md` and `docs/status.md` failed in zsh, the default shell on macOS, because zsh has a builtin named `log` (`zsh:log:1: too many arguments`). They now call `/usr/bin/log`.

## [0.1.0-beta.1] - 2026-12-05

First version. Tried by hand on one MacBook Air with macOS 15.7.3, on battery and with an external display, with and without Bluetooth headphones. macOS 13, 14, 26 and 27 and Intel Macs were not tried.

### Added

- Closing the lid mutes every physical sound output, switches Wi-Fi off, then Bluetooth, and writes down what was on before. Opening the lid switches on only what was on, and puts mute state and volume back. Whatever you had switched off yourself stays off. Sound goes first because a Bluetooth headphone that disappears makes the speakers the output, and they have to be muted already.
- The remembered state goes to `state.json` in `~/Library/Application Support/wifinap` before anything is switched, and survives a crash or a restart. A second lid close without an open in between does not overwrite it (see ADR 0004). Without that, the second close would remember "off" and the lid open would leave everything off.
- Sleep is never held up: wifinap confirms the system's sleep request as soon as its work is done and after two seconds at the latest, even if Bluetooth does not answer.
- `wifinap install`, `uninstall [--purge]`, `status` and `config`, and `make install`. `uninstall` restores what is remembered before it removes anything, and never switches anything off. Times in `status` (`saved:`, `paused:`) are local time with the offset, for example `2026-11-30T01:53:20+0100`.
- Options `exemptClamshell` and `keepMuted`.
- `wifinap-probe`, a separate program for checking the adapters on a real Mac. It is built with the package and not installed. `wifinap-probe bluetooth check` looks up the private Bluetooth functions without calling them (exit 0 when both are found, 1 otherwise).
- `wifinap status` says why Bluetooth reads `missing`: `control function not found` or `unexpected answer from control function`.
- CI on pinned `macos-15`, `macos-15-intel` and `macos-26` images. The Intel row catches compile and test errors, not hardware faults. It builds in release mode, runs the tests, checks that the embedded `Info.plist` is in `wifinap` and not in `wifinap-probe`, and that the Bluetooth functions can be found.
- Wi-Fi is switched through CoreWLAN on the interface CoreWLAN reports, never through the network service switch (`networksetup -setnetworkserviceenabled`), which switches a network service and not the radio.
- A page on why the Mac still wakes at night (`docs/night-wakes.md`), with the ways to reduce it and what was measured.
- Option `onlyOnBattery`: on mains power, a lid close, `WillSleep` and a start with the lid closed switch nothing. Restoring does not depend on the power source. If the adapter is pulled with the lid closed and the Mac then sleeps, `WillSleep` closes as usual. A power source that cannot be read counts as battery.
- `wifinap pause [30m|2h|1d]` and `wifinap resume`. A pause is the date `pausedUntil` in the defaults, compared with the clock at each event; there is no timer. Without a duration it lasts until `resume`. While it is active a close switches nothing off; every restore and `uninstall` ignore it, so a pause never leaves the radios off after the lid opens. `status` shows `paused: no`, `until <time>` or `until resume`, and `uninstall --purge` removes it. An invalid duration prints a message and exits with code 2.
- Hand switching in clamshell mode: with the lid closed and the Mac awake, a radio you switch on by hand is noticed within about 10 seconds and left alone at the restore (`wifi taken over by hand` in the log). The check runs only while awake, so it never wakes the Mac. A radio switched on and off again within one 10-second check goes unnoticed.
- `status` shows when the Bluetooth permission is refused (`bluetooth: not authorized (denied)`, with the place in System Settings), and why Wi-Fi switching may not work: `switching needs an administrator password` when a system policy asks for one, and `last switch failed: <domain> <code>` from the log of the past 24 hours. Before this, only the log had the error code.
- `README.md` section "Tested on", with what has been tried by hand and an invitation to report other Macs, and issue forms for "Works on my Mac" and bug reports.
- The service reads the Bluetooth permission before each Bluetooth switch. Only `denied` and `restricted` skip the switch (log `bluetooth not authorized`); Wi-Fi and sound go on. `notDetermined` still switches, because on macOS 15.7.3 the private function works without a grant. See the addendum to ADR 0002.

### Fixed

Found while checking the first build by hand. None of these was ever in a release.

- **Bluetooth did not switch off.** The controller applies a power change asynchronously. Reading the state back right after the call returned the old state, so every switch-off looked like a failure. A short-lived program such as `wifinap-probe` also ended before the change arrived, and Bluetooth stayed on. A switch now polls the state every 50 ms until it matches or the time limit of the attempt ends. Measured on macOS 15.7.3: off takes about 70 to 150 ms, on about 450 to 550 ms.
- **`status` reported "not running" for a running service.** The single-instance lock was kept alive with `withExtendedLifetime` around a call that never returns. An optimized build drops the end of that lifetime, so the lock was released right after start. A second instance would not have waited either. The lock now sits in a `withExtendedLifetime` around the run loop call. Checked with `lsof`: the service holds `run.lock`.
- **Wi-Fi, Bluetooth and sound stayed off after opening the lid.** When another program delays sleep, the Mac does not sleep right after the sleep request, and the notification that normally triggers the restore only arrives after the next real sleep and wake. In a test with a battery utility the lid was open for 32 seconds with everything off. The lid-open message of a real wake still reports reduced capabilities (no audio); a lid open with full capabilities means the Mac never slept, and wifinap restores at once in that case.
- **A restore cut short by sleep could leave everything off for good.** If the system went to sleep while the radios were already marked as restored, wifinap switched them off again without saving, and the next lid open found nothing to restore. The forced switch-off now applies only while the saved state is still active; otherwise the normal close runs and saves first.
- **A restore cut short by sleep could leave the sound muted and its volume lost.** If the sleep came after the sound was already restored, the switch-off muted it again, but its saved entries were still marked as restored. At the next lid open there was nothing to put back: the sound stayed muted and the volume was gone. The entries are now opened again as soon as the sound is muted again, and written to `state.json`.
- **Too little time for Wi-Fi in a dark wake.** The short switch-off budget after the sleep request was meant to end when sleep is confirmed. It ended with the next `HasPoweredOn`, which never comes in a dark wake, so a later lid close there gave Wi-Fi 700 ms instead of 2 s.
- **A Mac that woke dark with the lid closed could switch Wi-Fi on just to switch it off again.** The second restore attempt after two seconds is now skipped when a sleep request arrives in the meantime.
- **Restoring Wi-Fi had no second try**, while Bluetooth did. A cold start can take a moment, so a restore that does not read back "on" is retried once after two seconds.
- **`uninstall` always said it had restored the radios**, also when nothing was saved. It now says "nothing saved to restore" in that case, and also when the saved file is damaged and could not be read.
- **`wifinap-probe` cut long event names** such as `lidClosed(causesSleep: false)` at a fixed column width.
- **A Bluetooth headphone's hardware address could land in the log.** The log line for a new sound device printed the whole event, including the device UID, and the log is public. The line now names the event only.
- **The embedded `Info.plist` was not bound to the program.** The linker only embeds the file, so `codesign -dvv` showed `Info.plist=not bound` and the Bluetooth usage text, the safeguard for macOS 26, was not tied to the signature. Signing again with `codesign --force -s -` binds it. `make build` does this now, and CI fails on an unbound plist. Every new build is a new program to macOS, because an ad hoc signature names the code hash only; if macOS asks for the Bluetooth permission again after an update, give it again.
- **A restore cut short by sleep ignored a pause and `onlyOnBattery`.** The switch-off that follows a cut-short restore ran on its own path, which did not go through the rule that every other close uses. With a pause active, or `onlyOnBattery` set on mains power, it still switched everything off. It now applies the same rule and keeps the radios and the sound as they are.
- **A failed switch-off could be mistaken for a radio you took over.** The first hand-switch check read a radio as "on" and marked it taken over, also when wifinap's own switch-off had failed or been skipped, so the restore left it alone and the log claimed a hand switch that never happened. A radio now counts as taken over only after it read "off" since the lid closed.
- **A restore cut short by sleep switched a radio off that you had switched on by hand.** The forced switch-off after a cut-short restore did not look at the radios you had taken over, so a radio marked `wasOn: false` went off again. It now leaves those radios alone.
