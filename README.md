# wifinap

[![ci](https://github.com/muellerei/wifinap/actions/workflows/ci.yml/badge.svg)](https://github.com/muellerei/wifinap/actions/workflows/ci.yml)
[![MIT license](https://img.shields.io/github/license/muellerei/wifinap)](LICENSE)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-blue)](#install)
[![Swift 6](https://img.shields.io/badge/Swift-6-orange)](Package.swift)

Close the lid of your MacBook and wifinap switches Wi-Fi and Bluetooth off and mutes the sound. Open the lid and it puts back what was on before. Whatever you had switched off yourself stays off.

![What wifinap does when the lid closes and opens: Wi-Fi and Bluetooth go off and the sound is muted; when the lid opens, what was on comes back, and a Bluetooth you had switched off yourself stays off](docs/images/lid.svg)

*Drawn, not recorded: an illustration of the sequence.*

It writes down what was on before it switches anything, so a crash or a restart does not lose it. It also works in clamshell mode, with the lid closed and an external display attached, where the Mac stays awake; an option leaves that case alone. When the Mac wakes with the lid closed, for maintenance or because of a notification, it switches nothing on. It runs as a small background service in your user session. You do not operate it; `wifinap status` shows what it did.

<p align="center">
  <a href="#install">Install</a> · <a href="#why">Why</a> · <a href="#what-makes-it-different">What makes it different</a> · <a href="#what-it-does">What it does</a> · <a href="#options">Options</a> · <a href="#what-it-can-reach">What it can reach</a> · <a href="#limits">Limits</a> · <a href="CHANGELOG.md">Changelog</a> · <a href="CONTRIBUTING.md">Contributing</a>
</p>

## Install

Requirements: macOS 13 or later to build, and the Command Line Tools (`xcode-select --install`) with Swift 6. Xcode is not needed. Only macOS 15.7.3 has been tried by hand, on one MacBook Air with Apple silicon. See [Limits](#limits).

```bash
git clone https://github.com/muellerei/wifinap.git
cd wifinap
make install
```

`make install` builds the release binary, copies it into the `bin` folder under `PREFIX` (the `.local` folder in your home directory unless you set `PREFIX`), and runs `wifinap install`. That writes `~/Library/LaunchAgents/net.muellerei.wifinap.plist` and loads it, so the service starts at every login and launchd restarts it if it stops. To use the `wifinap` command by name, that `bin` folder has to be on your `PATH`; the service itself does not depend on it, because the plist holds the full path.

The first time the service loads, macOS may tell you that a new background item was added. That is the LaunchAgent.

Running `make install` again updates the program. The new file goes in next to the old one and replaces it with `mv`, because on Apple silicon the kernel ends a process whose program file is overwritten in place.

### Check that it runs

```bash
wifinap status
```

`service: running` means the LaunchAgent is loaded and the service holds its lock. To see it work, close the lid, wait a moment, open it and run `wifinap status` again. The last lines are the log entries of the past 24 hours. This is a real run, shortened: the full output also has an `event …` line per event and a `saved state: …` line at each close.

```text
$ wifinap status
service: running
lid: open
wifi: on
bluetooth: on
saved: none
exemptClamshell: false
keepMuted: false

2026-12-03 12:39:49.705 Df wifinap[50734:21398c] [net.muellerei.wifinap:run] audio muted: 2 device(s)
2026-12-03 12:39:49.891 Df wifinap[50734:21398c] [net.muellerei.wifinap:run] wifi off: read back off
2026-12-03 12:39:50.619 Df wifinap[50734:21398c] [net.muellerei.wifinap:run] bluetooth off: read back off
2026-12-03 12:41:54.782 Df wifinap[50734:21398c] [net.muellerei.wifinap:run] wifi on: read back on
2026-12-03 12:41:55.215 Df wifinap[50734:21398c] [net.muellerei.wifinap:run] bluetooth on: read back on
2026-12-03 12:41:55.220 Df wifinap[50734:21398c] [net.muellerei.wifinap:run] audio restored: 1 of 1 device(s)
```

## Why

A Mac with the lid closed is not always asleep. It wakes for short maintenance periods, and apps use them to reach the network. On the Mac this was measured on (a MacBook Air with macOS 15.7.3), the power log showed 58 dark wakes in eight days, mostly hourly and 45 seconds long, with up to 949 connection attempts in one wake. Wi-Fi was off, switched by hand before closing the lid, and every attempt failed with "No network route". wifinap does that switch-off for you, and for Bluetooth too, and puts everything back when you open the lid. It does not stop the Mac from waking: see [Fewer night wakes](#fewer-night-wakes).

wifinap also mutes every physical output when the lid closes, so the Mac makes no sound while it is closed, and puts mute state and volume back when you open it.

## What makes it different

- **Wi-Fi, Bluetooth and sound in one tool.** One lid close switches all three. Sound is muted before Bluetooth goes off, because a Bluetooth headphone that disappears makes the speakers the output.
- **Works in clamshell mode.** With an external display the Mac stays awake with the lid closed, and wifinap still switches. `exemptClamshell` leaves that case alone, and wifinap then switches when the Mac goes to sleep.
- **Switches on only what was on.** A radio you had switched off yourself stays off. A sound output keeps its own mute state and volume.
- **Quiet in a wake with the lid closed.** Maintenance wakes and notification wakes switch nothing on.
- **The memory goes to disk first.** The remembered state is written before anything is switched, and it survives a crash and a restart. A second lid close without an open in between does not overwrite it.
- **Never holds up sleep.** wifinap confirms the system's sleep request within two seconds, even if Bluetooth does not answer.
- **Reads every radio back.** Each switch is checked and the result goes to the system log, so `wifinap status` can show what happened.
- **No administrator rights, no network connections, no packages to install.** See [What it can reach](#what-it-can-reach).
- **Built and tested on macOS 15 and macOS 26** in CI on every push, including a check that the private Bluetooth function is still present.

## What it does

When the lid closes, in this order:

1. It remembers whether Wi-Fi and Bluetooth were on, and the mute state and volume of each sound output. The memory goes to disk before anything is switched.
2. It mutes every physical sound output. Virtual and aggregate devices (BlackHole, conferencing software) are left alone.
3. It switches Wi-Fi off, then Bluetooth.
4. It reads each radio back and writes the result to the system log.

When the lid opens, it switches on only what was on before, and puts the mute state and volume of each output back. It never switches anything off while restoring. macOS reconnects to your network and to your Bluetooth devices by itself; wifinap does not store network names or device lists.

If a Bluetooth headphone was the output, it is gone after Bluetooth goes off and the speakers become the output. Both are muted when the lid closes. A headphone that reconnects within ten minutes after the restore gets its sound back.

## What it does not do

- It does not react to sleep with the lid open. Closing the lid is the trigger; if the Mac goes to idle sleep with the lid open, nothing is switched. (Sleep with the lid already closed counts as closing, see `exemptClamshell`.)
- It does not stop the Mac from waking up at night. See [Fewer night wakes](#fewer-night-wakes).
- It does not switch anything on when the Mac wakes with the lid closed, whether for maintenance or because a notification turned the display on.
- It has no menu bar icon and no window. It needs no administrator rights and makes no network connections.
- It does not support several users logged in at the same time.

Clamshell mode (lid closed, external display attached) is covered under [Options](#options) and [Limits](#limits).

## Options

```bash
wifinap config                      # show all options
wifinap config keepMuted            # show one
wifinap config keepMuted true       # set one
```

Values are `true` or `false`. A change takes effect at the next lid event; the service does not need a restart. The options live in the defaults domain `net.muellerei.wifinap`, so `defaults read net.muellerei.wifinap` shows them once one has been set.

| Option | Default | Effect |
|---|---|---|
| `exemptClamshell` | `false` | With an external display attached and the Mac staying awake with the lid closed, closing the lid switches nothing. If the Mac then goes to sleep with the lid closed (you unplug the power adapter, or it idles), wifinap switches everything off at that point. |
| `keepMuted` | `false` | Opening the lid leaves the sound as it is. Closing the lid still mutes; wifinap just does not remember the old values. |

An unknown option name or a value other than `true` or `false` prints a message on stderr and exits with code 2. Nothing is written.

## Status

`wifinap status` prints one `key: value` line per item, an empty line, then the last ten log lines of the past 24 hours. It exits with 0 even when the service is not running.

| Line | Values |
|---|---|
| `service` | `running` or `not running` |
| `lid` | `open`, `closed` or `unknown` |
| `wifi`, `bluetooth` | `on`, `off`, `missing` (no module, or no control function) or `unreadable` |
| `saved` | `none`; `active since <time>, open audio entries: <n>` while the lid is closed; `inactive since <time>, …` after a restore while sound entries are still waiting (entries that expire after ten minutes stay until the next lid close); `unreadable (…)` for a damaged file |
| `exemptClamshell`, `keepMuted` | the options |

When Bluetooth reads `missing`, the line says why. `bluetooth: missing (control function not found)` means the system no longer offers the private function wifinap uses to switch Bluetooth, so wifinap leaves Bluetooth alone; Wi-Fi and sound are still switched. `bluetooth: missing (unexpected answer from control function)` means the function exists but answered something wifinap does not know. In both cases, please open an issue with your macOS version.

The log lines come from `/usr/bin/log show` for the subsystem `net.muellerei.wifinap`. If your account is not allowed to read them, `status` shows everything else and prints the command to run with `sudo`. The same lines are available by hand:

```bash
log show --predicate 'subsystem == "net.muellerei.wifinap"' --last 1h
```

## Uninstall

```bash
wifinap uninstall
```

This stops the service and restores whatever is remembered (it never switches anything off), then removes the LaunchAgent plist and the remembered state. It prints whether anything was restored. `wifinap uninstall --purge` also removes the options.

The program file stays where `make install` put it; delete it from the `bin` folder under your `PREFIX` if you want it gone.

## What it can reach

- **Network:** nothing. The program has no network code and opens no connection.
- **Rights:** it runs as you, in your login session, and needs no administrator rights.
- **Files:** the saved state and a lock file in `~/Library/Application Support/wifinap`, the LaunchAgent plist in `~/Library/LaunchAgents`, and the options in the defaults domain `net.muellerei.wifinap`. The saved state holds, per radio, whether it was on, and per physical sound output its device ID, mute state and volume. It holds no network names and no list of Bluetooth devices.
- **Log:** the system log, subsystem `net.muellerei.wifinap`: events, what was switched and the read-back result, error codes.
- **Programs it starts:** `/bin/launchctl` on install and uninstall, `/usr/bin/log` for `wifinap status`.
- **Bluetooth:** there is no public call to switch the Bluetooth controller. wifinap looks up a private function that IOBluetooth exports and calls it. If a macOS update removes it, wifinap leaves Bluetooth alone and says so. See [Limits](#limits) and [ADR 0003](docs/adr/0003-private-bluetooth-call-via-dlsym.md).

## Limits

- **Tested only on macOS 15.7.3.** macOS 26 and 27 have not been tried. Under macOS 26, another tool that switches Bluetooth this way was reported to crash without a Bluetooth usage description. wifinap carries one in an embedded `Info.plist` as a safeguard; whether macOS 26 reads it has not been tested. CI builds and tests wifinap on macOS 15 and macOS 26 and checks on both that the private Bluetooth function is still present (`wifinap-probe bluetooth check`) and that the usage text is embedded in the `wifinap` binary. Whether macOS 26 actually reads that text when wifinap switches Bluetooth only a real Mac running macOS 26 can show.
- **Bluetooth uses a private macOS function.** There is no public interface for switching the Bluetooth controller. A macOS update can remove the function without notice. Then wifinap logs it and `wifinap status` shows `bluetooth: missing`; Wi-Fi and sound keep working. Wi-Fi, sound, the lid and sleep notifications use public interfaces (CoreWLAN, CoreAudio, IOKit), so the risk there is low.
- **Clamshell mode and Bluetooth input devices.** By default wifinap switches everything off when you close the lid with an external display, so a Bluetooth mouse or keyboard stops working until you switch Bluetooth on yourself or open the lid. `exemptClamshell` helps only while the Mac stays awake. When it falls asleep with the lid closed, Bluetooth goes off and a Bluetooth keyboard cannot wake it. Waking it with a wired keyboard or mouse does not switch anything back on; Wi-Fi and Bluetooth stay off until you open the lid or switch them on yourself. What you switch on by hand during clamshell mode stays on until the next lid close; wifinap does not switch it off again.
- **One user.** With several users logged in at once, behaviour is not defined.
- **Nothing at the login window.** The service runs in a user's graphical session. While nobody is logged in, there is no service and nothing is switched.
- **Managed Macs.** If a policy such as `requireAdministratorForPower` makes switching Wi-Fi need administrator rights, `setPower` fails. wifinap logs the error code and carries on. This has not been tried on a managed Mac.
- **`log show`.** `wifinap status` reads the log with `/usr/bin/log show`. Where that is refused, you get the hint described under [Status](#status) instead of the log lines.
- **Slow Bluetooth.** The first Bluetooth access after a start can take about 3 seconds (measured). The service reads Bluetooth once at start to get past that, and gives switching Bluetooth on two seconds per attempt. Switching off when the Mac goes to sleep gets what is left of the sleep deadline (at least 0.9 s), because wifinap confirms the system's sleep request within two seconds in any case, so it never holds up sleep; a Bluetooth switch that has not finished by then is logged.

## Fewer night wakes

This is a note for readers who want fewer wake-ups, not part of the tool. wifinap writes no power settings, needs no root, and does not stop the Mac from waking.

What it does is turn Wi-Fi and Bluetooth off before those wakes. On the Mac this was measured on (a MacBook Air with macOS 15.7.3), the power log showed 58 dark wakes in eight days, mostly hourly and 45 seconds long. During them, apps tried to reach the network, up to 949 attempts in one wake. Wi-Fi was off, switched by hand, and every attempt failed with "No network route".

Ways to reduce the wakes, from reading the system, the man page and third-party reports:

| Way | Effect | Cost | Rollback |
|---|---|---|---|
| Override of the `CoreSmartPowerNap` feature flag | Stopped the hourly `CSPNEvaluation` wakes here (see below). Others report the same on Sonoma 14 and macOS 26.1. | Needs root and a restart. Not documented or supported by Apple; an update may undo it. Side effects are unknown. | Delete the override file, restart |
| `pmset -a tcpkeepalive 0` | Others report it stops the two-hourly wakes of `mDNSResponder`. Probably no effect on the hourly ones (reports on Sonoma and macOS 26.1 saw them continue). Not tried here. | Needs root. May hurt Find My and connections kept alive in sleep. Not documented by Apple. | `pmset -a tcpkeepalive 1` |
| `pmset -a hibernatemode 25` | The kernel source shows it forces hibernation at every sleep on Apple silicon. Nobody has confirmed fewer wakes. Not tried here. | Needs root. Slower close and open, a memory image written at every sleep. | `pmset -a hibernatemode 3` |
| Location Services off (main switch) | Did not stop the hourly wakes here (see below). | Find My, Siri suggestions and every app that uses location stop working. Cannot be scheduled, only switched by hand. | Switch it back on; per-app permissions are kept |
| Time Machine automatic backups off, Contacts sync off | Less work in each wake, same number of wakes. Not tried here. | No automatic backups, no contacts sync | Switch them back on |

`powernap` and `womp` ("Wake for network access") were already `0` on this Mac and the wakes went on, so they do not help.

To set the feature flag override, copy `/System/Library/FeatureFlags/Domain/powerd.plist` to `/Library/Preferences/FeatureFlags/Domain/powerd.plist` (owner `root:wheel`, mode `0644`), change `Enabled` under `CoreSmartPowerNap` to `false`, and restart. To take it back, delete that file and restart. This was tried on macOS 15.7.3 only.

**Result on this Mac (macOS 15.7.3, as of 3 December 2026).** `CSPNEvaluation` requests by `powerd` stopped once the override was set: 43 in the seven days before, none since. The hourly dark wakes did not stop. They come from the Always-On Processor (`AOP.OutboxNotEmpty spu_queue_overflow_ep40`) about every 65 minutes. Behind endpoint 40 sits a sensor device named `cma`, read by `locationd`, and in the wake `locationd` empties its motion data buffer. That a full buffer is what triggers the wake is a guess. Turning Location Services off for a night did not stop these wakes: `locationd` kept the sensor device open and the `ep40` wakes went on.

No known switch (Power Nap, the flag, Location Services) stops these wakes. wifinap does not either, but it makes sure Wi-Fi and Bluetooth are off while they happen.

## How it works

The event table and the format of the remembered state are in [docs/design.md](docs/design.md). The reasons behind the larger choices are in [docs/adr](docs/adr).

## Contributing

New here? Ideas, questions and a quick "works on my setup" are all welcome. Here's how: [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE).
