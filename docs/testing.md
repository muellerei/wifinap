# How wifinap is tested

[Back to the README](../README.md)

Part of wifinap can be tested without a Mac doing anything: what to switch for which event. Part can only be tested on a real Mac with a real lid. This page says which is which, and how you can repeat the real part on your own Mac.

## Automated tests

```bash
make test
```

You need the Command Line Tools and Swift 6, nothing else. With only the Command Line Tools, plain `swift test` does not find the Testing framework; `make test` adds the search path when `xcode-select -p` points at them (see [CONTRIBUTING](../CONTRIBUTING.md#build-and-check)). The run ends with a line such as `Test run with N tests in M suites passed`; that line is the current count.

The tests never touch your Wi-Fi, Bluetooth or sound. The radios, the sound devices, the lid and the log are replaced by stand-ins that only record what they were asked to do. They fall into two groups, one per test target.

**`WifinapCoreTests`: plain functions, no system calls.**

- `DecisionTests`: `decide`, the function from an event and the current situation to a list of actions. Lid close and open, sleep with the lid open or closed, a wake with the lid closed, a repeated lid message, clamshell mode, the options, a pause, mains power, sound, restore, and `uninstall`.
- `SavedStateTests`: the format of the remembered state, the ten-minute window for sound entries, and the rule that decides when a radio counts as switched on by hand.
- `CommandParsingTests` and `CommandsTests`: the subcommands, `config`, the duration of `pause`, and the text of `wifinap status` (each line, `missing`, `not authorized`, the Wi-Fi notes, the last sleep, the log tail).
- `SleepTrackerTests` and `WakeKindTests`: the sleep record from a sequence of messages (a whole night replayed from measured values, when a sleep begins and ends, wakes that count once, the lines in the log) and the rules for usual wakes, each with a counter-check.
- `SleepResumeTests`: what happens to an open sleep when the service starts: dropped after a restart of the Mac or a missed end, otherwise continued with a gap.

**`WifinapSystemTests`: the adapters and the service, against stand-ins.**

- `RunServiceTests`: the service from event to switch. Order of the steps, sound before the radios, the two-second confirmation of sleep even when Bluetooth hangs, a restore that sleep cuts short, quick close and open one after the other, a pause, `onlyOnBattery`, and the hand-switch check in clamshell mode, and the sleep record: written beside the switching without delaying the sleep confirmation, and loaded when the service starts.
- `BluetoothTests`: switching with read-back, the second attempt when switching on, a function that is missing or answers something unknown, and the permission read.
- `TimeBudgetTests`: the time limits of the calls (see [Time limits](design.md#time-limits)).
- `StateStoreTests` and `SettingsStoreTests`: `state.json` (atomic write, a damaged file, another version) and the options and the pause in the defaults.
- `SleepStoreTests`: `sleep.json` (write and read back with milliseconds, a damaged file, another version) and the read-only wake readings.
- `RunLockTests`: the single-instance lock, including that it ends with its process.
- `CliTests`: `install` and `uninstall` against a recording stand-in for `launchctl` (`uninstall` also removes `sleep.json`), and `status` against a lock that is held or free.
- `LogSubsystemTests`: the log subsystem name against the embedded `Info.plist`, and the cut of long log lines.

## CI

[`ci.yml`](../.github/workflows/ci.yml) runs on every push and pull request, on three pinned images: `macos-15`, `macos-15-intel` and `macos-26`. The images are pinned so that a change of the runner does not alter the build unnoticed. The Intel row shows that the package builds and the tests pass there. It cannot show hardware faults.

Each row does this:

1. Builds in release mode and signs `wifinap` again with an ad hoc signature.
2. Runs `swift test`.
3. Checks that the embedded `Info.plist` is in `wifinap` (the Bluetooth usage text is found with `otool -P`).
4. Checks that the `Info.plist` is bound to the signature (`codesign -dvv` shows `Info.plist entries=`, not `Info.plist=not bound`). The reason is in [ADR 0002](adr/0002-bare-binary-with-embedded-info-plist.md).
5. Control check: `wifinap-probe` has no embedded `Info.plist`, so the check in step 3 must not find one there.
6. Runs `wifinap-probe bluetooth check`, which looks up the private Bluetooth functions without calling them. It fails when a macOS image no longer has them.

CI proves that the code builds and the logic holds on those images. It does not close a lid, so it says nothing about what macOS does around one.

## On a real Mac

Some things only a real Mac can tell: which notifications arrive when the lid closes and in which order, how long a switch takes, what a Bluetooth headphone does, whether a Mac stays awake with a display attached, whether macOS reconnects a device. [How macOS sleep, the lid and the radios behave](macos.md) lists what was measured this way.

Checked by hand on one MacBook Air with macOS 15.7.3 on 3 December 2026 (the setup is in [Tested on](../README.md#tested-on)):

- Lid close and open on battery without a display: everything off in a fraction of a second, everything back on opening. Wi-Fi switched off by hand before the close stayed off.
- Clamshell mode with an external display and the power adapter: switched at the close; with `exemptClamshell`, switched when the adapter was pulled and the Mac went to sleep.
- The service killed one second after the lid closed (`kill -9`): launchd restarted it at once, and opening the lid restored everything.
- A Bluetooth headphone as the sound output: Bluetooth off took 0.73 s instead of about 50 ms without it, and a headphone that reconnected 27 seconds after the open got its volume back.
- Five quick close and open pairs: close and restore never overlapped, and the end state matched the start.
- `install`, `status` and `uninstall`, `config`, `pause` and `resume`, a second `wifinap run` waiting for the first, and a Bluetooth radio switched on by hand in clamshell mode.

Several defects showed up only this way, for example `status` reporting "not running" for a running service and Bluetooth that did not switch off; they are in the [CHANGELOG](../CHANGELOG.md) under Fixed.

### `wifinap-probe`

`wifinap-probe` is a second program in the package for checking the adapters on a real Mac. It is built with the package and never installed:

```bash
swift build -c release
.build/release/wifinap-probe events                  # print lid and power notifications as they arrive
.build/release/wifinap-probe wifi read               # also: on, off
.build/release/wifinap-probe bluetooth read          # also: on, off
.build/release/wifinap-probe bluetooth check         # look the private Bluetooth functions up, call nothing
.build/release/wifinap-probe bluetooth auth          # read the Bluetooth permission, change nothing
.build/release/wifinap-probe audio list              # also: mute, restore
```

`events`, `bluetooth check`, `bluetooth auth` and the `read` and `list` forms only look. `on`, `off`, `mute` and `restore` switch your radios and sound for real. `events` is the quickest way to see what a lid close sends on your Mac: it prints each notification with the time since the start, the lid state, and whether the Mac is awake.

Before you go back to a version older than 0.1.0-beta.2 (for example to compare builds), run `wifinap uninstall` with the newer program first. The older program installs the LaunchAgent of the previous identifier, its service waits for the lock the newer service holds, and its `status` shows no log lines because they are written under another subsystem.

## Check it yourself

These three runs check the differences listed in [How it differs](../README.md#how-it-differs) on your own Mac. They need the service installed (`make install`) and running; `wifinap status` should say `service: running`. To read the log of a run:

```bash
/usr/bin/log show --predicate 'subsystem == "io.github.muellerei.wifinap"' --last 10m
```

### Who switched Wi-Fi

If Wi-Fi went off or on and you want to know which program did it, ask the system log for the Wi-Fi daemon's power requests:

```bash
/usr/bin/log show --last 1h --predicate 'process == "airportd" AND eventMessage CONTAINS "SET POWER"' --style compact
```

Each switch is one line. The message names the program and its process ID, for example `SET POWER OFF request received from pid 1234 (wifinap)`. If a different name stands there, another program switched Wi-Fi. Always write `/usr/bin/log`: in zsh, the default shell on macOS, plain `log` is a builtin and fails with `too many arguments`.

This was checked on macOS 15.7.3 only. On other versions the message may be worded differently.

### Bluetooth you switched off stays off

1. Switch Bluetooth off yourself, in Control Center or System Settings. Run `wifinap status`.
2. Close the lid and wait a minute or two. Open it again.
3. Run `wifinap status` and read the log.

Expected: before the close, `bluetooth: off`. After the open, `wifi: on`, `bluetooth: off` and `saved: none`. The log shows `wifi off` at the close and `wifi on` at the open, and no `bluetooth on` line: wifinap switches on only what was on.

### The service is killed with the lid closed

This needs a Mac that stays awake with the lid closed (an external display and the power adapter attached). Without that, the Mac sleeps at once and you cannot run a command after the close.

1. Run `wifinap status`; it should show `service: running`, `wifi: on`, `bluetooth: on`.
2. In a Terminal window, type `sleep 40; kill -9 "$(pgrep -f 'wifinap run')"` and press Return. Close the lid within the 40 seconds. The Mac stays awake and the display shows your desktop.
3. Wait a minute. Open the lid.
4. Run `wifinap status` and read the log.

Expected: the log shows the close (`wifi off`, `bluetooth off`), then a line `event started:` with nothing after the colon, written when launchd starts the service again about a second after the kill. The new service knows from `state.json` that a close has run and switches nothing. After the open the log shows `wifi on` and `bluetooth on`, and `wifinap status` shows `service: running`, `wifi: on`, `bluetooth: on`, `saved: none`.

### Clamshell with an external display

1. Attach an external display and the power adapter. Run `wifinap status`.
2. Close the lid. The display stays on and the Mac stays awake.
3. If you have a wired mouse or keyboard, run `wifinap status` now. Bluetooth is off, so a Bluetooth mouse or keyboard stops working until you open the lid ([Limits](limits.md)).
4. Open the lid, wait a few seconds, and read the log.

Expected: while the lid is closed, `lid: closed`, `wifi: off`, `bluetooth: off` and `saved: active since <time>`. In the log `audio muted: <n> device(s)`, `wifi off` and `bluetooth off` within about a second of the close (about half a second without a Bluetooth headphone). After the open, `wifi on`, `bluetooth on` and `audio restored`, and `saved: none`. With `exemptClamshell` set (`wifinap config exemptClamshell true`) the close switches nothing; everything goes off only when the Mac then falls asleep with the lid closed, for example when you pull the power adapter.

## Tell me how it went

If you ran any of this on your Mac, please say how it went with the [Works on my Mac form](https://github.com/muellerei/wifinap/issues/new?template=works-on-my-mac.yml). A half-filled form is fine. "It works" is a good report, and so is "it half works". The output of `wifinap status` and the log lines from a run help most. They hold times, process IDs and error codes, and no device names or hardware addresses; look them over before you paste them.
