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
  <a href="#install">Install</a> · <a href="#why">Why</a> · <a href="#what-makes-it-different">What makes it different</a> · <a href="#what-it-does">What it does</a> · <a href="#options">Options</a> · <a href="#what-it-can-reach">What it can reach</a> · <a href="#limits">Limits</a> · <a href="#tested-on">Tested on</a> · <a href="CHANGELOG.md">Changelog</a> · <a href="CONTRIBUTING.md">Contributing</a>
</p>

## Install

Requirements: the Command Line Tools (`xcode-select --install`) with Swift 6. Xcode is not needed. wifinap targets macOS 13 or later. CI builds and tests it on macOS 15 and 26, and it has been tried by hand on macOS 15.7.3 only, on one MacBook Air with Apple silicon. macOS 13 and 14 have not been tried. See [Tested on](#tested-on) and [Limits](#limits).

```bash
git clone https://github.com/muellerei/wifinap.git
cd wifinap
make install
```

`make install` builds the release binary, copies it into the `bin` folder under `PREFIX` (the `.local` folder in your home directory unless you set `PREFIX`), and runs `wifinap install`. That writes `~/Library/LaunchAgents/net.muellerei.wifinap.plist` and loads it, so the service starts at every login and launchd restarts it if it stops. To use the `wifinap` command by name, that `bin` folder has to be on your `PATH`; the service itself does not depend on it, because the plist holds the full path.

The first time the service loads, macOS may tell you that a new background item was added. That is the LaunchAgent.

The build signs the program again with an ad hoc signature (`codesign --force -s -`, part of `make build`). That binds the embedded `Info.plist` with the Bluetooth usage text to the program. See [Limits](#limits) for what this means for updates.

Running `make install` again updates the program. The new file goes in next to the old one and replaces it with `mv`, because on Apple silicon the kernel ends a process whose program file is overwritten in place.

### Check that it runs

```bash
wifinap status
```

`service: running` means a wifinap service holds its lock: normally the one the LaunchAgent started, but a `wifinap run` you started by hand counts too. To see it work, close the lid, wait a moment, open it and run `wifinap status` again. The last lines are the log entries of the past 24 hours. This is a real run, shortened: the full output also has an `event …` line per event and a `saved state: …` line at each close.

```text
$ wifinap status
service: running
lid: open
wifi: on
bluetooth: on
saved: none
paused: no
exemptClamshell: false
keepMuted: false
onlyOnBattery: false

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
- **A radio you switch on by hand stays on.** In clamshell mode, if you switch Wi-Fi or Bluetooth on yourself while the lid is closed, wifinap notices and does not switch it on again, or off, when you open the lid.
- **Quiet in a wake with the lid closed.** Maintenance wakes and notification wakes switch nothing on.
- **The memory goes to disk first.** The remembered state is written before anything is switched, and it survives a crash and a restart. A second lid close without an open in between does not overwrite it.
- **Leaves the radios alone when you ask.** `onlyOnBattery` skips the switch-off on mains power, and `wifinap pause` skips it for a while. Neither ever stops the restore.
- **Never holds up sleep.** wifinap confirms the system's sleep request within two seconds, even if Bluetooth does not answer. Calls that can block (radios, files, sound) run with a time limit on helper threads; short registry and settings reads run directly.
- **Reads every radio back.** Each switch is checked and the result goes to the system log, so `wifinap status` can show what happened.
- **No administrator rights, no network connections, no packages to install.** See [What it can reach](#what-it-can-reach).
- **Built and tested in CI on macOS 15 (Apple silicon and Intel) and macOS 26** on every push, including a check that the private Bluetooth function is still present and that the signature binds the `Info.plist`. What has been tried by hand on a real Mac is listed under [Tested on](#tested-on).

## What it does

When the lid closes, in this order:

1. It remembers whether Wi-Fi and Bluetooth were on, and the mute state and volume of each sound output. The memory goes to disk before anything is switched.
2. It mutes every physical sound output. Virtual and aggregate devices (BlackHole, conferencing software) are left alone.
3. It switches Wi-Fi off, then Bluetooth.
4. It reads each radio back and writes the result to the system log.

When the lid opens, it switches on only what was on before, and puts the mute state and volume of each output back. It never switches anything off while restoring. macOS reconnects to your network and to your Bluetooth devices by itself; wifinap stores no network names and no list of paired devices.

With the lid closed and the Mac awake (clamshell), switching Wi-Fi or Bluetooth on by hand wins: wifinap notices within about 10 seconds, remembers the radio as taken over, and does not switch it on again when the lid opens. It only counts a radio as taken over after it has read "off" since the lid closed, so a switch-off that failed is not mistaken for your doing.

If a Bluetooth headphone was the output, it is gone after Bluetooth goes off and the speakers become the output. Both are muted when the lid closes. A headphone that reconnects within ten minutes after the restore gets its sound back. In a test the headphone came back after 13 minutes with its volume and mute state unchanged: it keeps both itself, so wifinap had nothing to put back. macOS does not always reconnect a headphone that was switched off on its own, with or without wifinap (checked: it stayed unconnected without wifinap as well). If it does not come back, connect it in the Bluetooth menu.

## What it does not do

- It does not react to sleep with the lid open. Closing the lid is the trigger; if the Mac goes to idle sleep with the lid open, nothing is switched. (Sleep with the lid already closed counts as closing, see `exemptClamshell`.) The same holds when another app puts the Mac to sleep: on the test Mac, AlDente Pro 1.40.2 did so seven times in two days, twice after the lid had been open again for a second. `pmset -g log | grep "Software Sleep pid="` shows which process asked for sleep.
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
wifinap pause 2h                    # leave the radios alone for two hours
wifinap resume                      # end the pause
```

Values are `true` or `false`. A change takes effect at the next lid event; the service does not need a restart. The options live in the defaults domain `net.muellerei.wifinap`, so `defaults read net.muellerei.wifinap` shows them once one has been set.

| Option | Default | Effect |
|---|---|---|
| `exemptClamshell` | `false` | With an external display attached and the Mac staying awake with the lid closed, closing the lid switches nothing. If the Mac then goes to sleep with the lid closed (you unplug the power adapter, or it idles), wifinap switches everything off at that point. |
| `keepMuted` | `false` | Opening the lid leaves the sound as it is. Closing the lid still mutes; wifinap just does not remember the old values. |
| `onlyOnBattery` | `false` | On mains power, closing the lid, going to sleep with the lid closed and a start with the lid closed switch nothing. Restoring does not depend on the power source. If you unplug the adapter and the Mac then sleeps with the lid closed, wifinap switches everything off at that point. A power source that cannot be read counts as battery. |

An unknown option name or a value other than `true` or `false` prints a message on stderr and exits with code 2. Nothing is written.

### Pause

`wifinap pause [30m|2h|1d]` leaves the radios alone for that long, or until `wifinap resume` when you give no duration. A duration is a whole number from 1 to 9999 followed by `m`, `h` or `d`; anything else prints a message on stderr and exits with code 2, and nothing is written. Restoring on wake and `wifinap uninstall` always run, so a pause never leaves the radios off after you open the lid. `wifinap status` shows `paused: no`, `until <time>` or `until resume`. A pause that ran out needs no clean-up: `status` reads `paused: no`. `wifinap pause` and `wifinap resume` print what they did (`paused until <time>`, `paused until resume`, `resumed`).

## Commands

`wifinap` with no command, or with one it does not know, prints the list of commands on stderr and exits with code 2. `install`, `status` and `resume` take no arguments: given one, they print `wifinap <command>: takes no arguments` on stderr and exit with code 2.

## Status

`wifinap status` prints one `key: value` line per item, an empty line, then the last ten log lines of the past 24 hours. It exits with 0 even when the service is not running.

| Line | Values |
|---|---|
| `service` | `running` (a service holds the lock, also one started by hand with `wifinap run`) or `not running` |
| `lid` | `open`, `closed` or `unknown` |
| `wifi`, `bluetooth` | `on`, `off`, `missing` (no module, or no control function) or `unreadable`; see the notes below for what can follow in brackets |
| `saved` | `none`; `active since <time>, open audio entries: <n>` while the lid is closed; `inactive since <time>, …` after a restore while sound entries are still waiting (entries that expire after ten minutes stay until the next lid close); `unreadable (…)` for a damaged file |
| `paused` | `no`, `until <time>` or `until resume` |
| `exemptClamshell`, `keepMuted`, `onlyOnBattery` | the options |

When Bluetooth reads `missing`, the line says why. `bluetooth: missing (control function not found)` means the system no longer offers the private function wifinap uses to switch Bluetooth, so wifinap leaves Bluetooth alone; Wi-Fi and sound are still switched. `bluetooth: missing (unexpected answer from control function)` means the function exists but answered something wifinap does not know. In both cases, please open an issue with your macOS version.

When macOS has refused wifinap access to Bluetooth, the line reads `bluetooth: not authorized (denied)` (or `restricted`), followed by the place to allow it: System Settings > Privacy & Security > Bluetooth. wifinap then leaves Bluetooth alone; Wi-Fi and sound are still switched.

The `wifi` line carries a note in brackets in two cases. `wifi: on (switching needs an administrator password)` means a system policy asks for an administrator password to switch Wi-Fi, so wifinap cannot switch it. `wifi: off (last switch failed: <domain> <code>)` names the error of the last Wi-Fi switch attempt in the log of the past 24 hours, if that attempt failed. A later attempt that worked clears it. Both notes can appear together.

All times in `status` are in your local time with the offset, for example `2026-11-30T01:53:20+0100`. This holds for `saved:` and `paused:`; the log lines keep the format of `log show`.

If the log of the past 24 hours holds no line of wifinap, the log part reads `(no protocol lines in the last 24 hours)`.

The log lines come from `/usr/bin/log show` for the subsystem `net.muellerei.wifinap`. If your account is not allowed to read them, `status` shows everything else and prints the command to run with `sudo`. The same lines are available by hand:

```bash
log show --predicate 'subsystem == "net.muellerei.wifinap"' --last 1h
```

## Uninstall

```bash
wifinap uninstall
```

This stops the service and restores whatever is remembered (it never switches anything off), then removes the LaunchAgent plist and the remembered state. It prints whether anything was restored. `wifinap uninstall --purge` also removes the options and a pause.

The program file stays where `make install` put it; delete it from the `bin` folder under your `PREFIX` if you want it gone.

## What it can reach

- **Network:** nothing. The program has no network code and opens no connection.
- **Rights:** it runs as you, in your login session, and needs no administrator rights.
- **Files:** the saved state and a lock file in `~/Library/Application Support/wifinap`, the LaunchAgent plist in `~/Library/LaunchAgents`, and the options and the pause (`pausedUntil`) in the defaults domain `net.muellerei.wifinap`. The saved state holds, per radio, whether it was on, and per physical sound output its device ID, mute state and volume. For a Bluetooth output that device ID is the hardware address of the device, and the file stays on your Mac. It holds no network names and no list of paired devices. An entry is done once its sound is put back, and the file goes when the last open entry is done. An entry that is not put back within ten minutes of the restore expires and stays in the file until the next lid close replaces it.
- **Log:** the system log, subsystem `net.muellerei.wifinap`: events, what was switched and the read-back result, error codes.
- **Programs it starts:** `/bin/launchctl` on install and uninstall, `/usr/bin/log` for `wifinap status`.
- **Bluetooth:** there is no public call to switch the Bluetooth controller. wifinap looks up a private function that IOBluetooth exports and calls it. If a macOS update removes it, wifinap leaves Bluetooth alone and says so. It also reads the Bluetooth permission macOS holds for it (`CBManager.authorization`, a class property: no window, no Bluetooth scan). With `onlyOnBattery` it reads the power source, and every 10 seconds in clamshell mode it reads the state of the radios. See [Limits](#limits) and [ADR 0003](docs/adr/0003-private-bluetooth-call-via-dlsym.md).

## Limits

- **Tried by hand on macOS 15.7.3 only.** macOS 13, 14, 26 and 27, Intel Macs and other MacBooks have not been tried; see [Tested on](#tested-on). Under macOS 26, another tool that switches Bluetooth this way was reported to crash without a Bluetooth usage description. wifinap carries one in an embedded `Info.plist`, and `make build` signs the program again so that the signature binds it (`codesign -dvv` then shows `Info.plist entries=`). CI builds and tests wifinap on macOS 15 (Apple silicon and Intel) and macOS 26, checks on all of them that the private Bluetooth function is still present (`wifinap-probe bluetooth check`), and that the usage text is embedded in the `wifinap` binary and bound to the signature. Whether macOS 26 actually reads that text when wifinap switches Bluetooth only a real Mac running macOS 26 can show.
- **Bluetooth permission and updates.** wifinap reads the Bluetooth permission macOS holds for it at every switch. Only an explicit refusal (`denied` or `restricted`) stops it from switching Bluetooth; it logs `bluetooth not authorized` and carries on with Wi-Fi and sound. A permission that was never asked for (`notDetermined`) does not stop it, because on macOS 15.7.3 the private function works without one. The program is signed ad hoc, so macOS knows it by its code hash alone, and every new build counts as a new program. If macOS asks for the permission after an update, or `status` shows `bluetooth: not authorized`, allow it again in System Settings > Privacy & Security > Bluetooth.
- **Bluetooth uses a private macOS function.** There is no public interface for switching the Bluetooth controller. A macOS update can remove the function without notice. Then wifinap logs it and `wifinap status` shows `bluetooth: missing`; Wi-Fi and sound keep working. Wi-Fi, sound, the lid and sleep notifications use public interfaces (CoreWLAN, CoreAudio, IOKit), so the risk there is low.
- **Clamshell mode and Bluetooth input devices.** By default wifinap switches everything off when you close the lid with an external display, so a Bluetooth mouse or keyboard stops working until you switch Bluetooth on yourself or open the lid. `exemptClamshell` helps only while the Mac stays awake. When it falls asleep with the lid closed, Bluetooth goes off and a Bluetooth keyboard cannot wake it. Waking it with a wired keyboard or mouse does not switch anything back on; Wi-Fi and Bluetooth stay off until you open the lid or switch them on yourself. What you switch on by hand during clamshell mode stays on until the next lid close; wifinap does not switch it off again. See the next item for the limits of hand switching.
- **Hand switching in clamshell mode.** wifinap checks the radios every 10 seconds, only while the Mac is awake with the lid closed. A radio switched on and off again within one check goes unnoticed, and wifinap switches it on at the restore. Asleep nothing is checked, so this never wakes the Mac. A radio counts as taken over only once it has read "off" since the lid closed; the note of which radios were seen off lives in memory, so after a restart of the service it is empty and the check starts again from the next reading of "off". A radio you took over stays on if the Mac later falls asleep with the lid closed, because the saved state is already active and the sleep switches nothing.
- **One user.** With several users logged in at once, behaviour is not defined.
- **Nothing at the login window.** The service runs in a user's graphical session. While nobody is logged in, there is no service and nothing is switched.
- **Managed Macs.** If a policy such as `requireAdministratorForPower` makes switching Wi-Fi need administrator rights, `setPower` fails. wifinap logs the error code and carries on. This has not been tried on a managed Mac.
- **`log show`.** `wifinap status` reads the log with `/usr/bin/log show`. Where that is refused, you get the hint described under [Status](#status) instead of the log lines.
- **Slow Bluetooth.** The first Bluetooth access after a start can take about 3 seconds (measured). The service reads Bluetooth once at start to get past that, and gives switching Bluetooth on two seconds per attempt. Switching off when the Mac goes to sleep gets what is left of the sleep deadline (normally at least 0.9 s; the quick read of the Bluetooth permission before each switch comes off that), because wifinap confirms the system's sleep request within two seconds in any case, so it never holds up sleep; a Bluetooth switch that has not finished by then is logged.

## Tested on

wifinap has been tried by hand on the setups below and on no others. It most likely runs on other macOS versions and Macs too: it targets macOS 13 or later, and CI builds and tests it on macOS 15 (Apple silicon and Intel) and macOS 26. macOS 13 and 14 have not been built or run. A CI run catches compile and test errors, not hardware faults, so "most likely" is as far as I can go.

| Mac | macOS | Date | What was tried |
|---|---|---|---|
| MacBook Air, Apple silicon | 15.7.3 | 3 December 2026 | Lid close and open on battery and with an external display, with and without Bluetooth headphones |
| MacBook Air, Apple silicon | 15.7.3 | 3 December 2026 | After signing the program again: lid close and open; `onlyOnBattery` (on mains nothing is switched, on battery everything goes off and comes back); `pause 30m` and `resume`; a Bluetooth headphone that came back after 13 minutes |
| MacBook Air, Apple silicon | 15.7.3 | 3 December 2026 | Clamshell mode with an external display, on mains: Bluetooth switched on and off again with the lid closed (from the command line, `wifinap-probe`) was taken over within 4 seconds and left off when the lid opened; without that, everything came back |

**Would you try it?** macOS 13, 14, 26 and 27, Intel Macs and other MacBooks are the gaps, and every one of them would help. Any report is welcome, and so is a short "works on my Mac". Half-filled is fine. The form asks for the Mac model, the macOS version and the output of `wifinap status`, and takes a minute: [Works on my Mac](https://github.com/muellerei/wifinap/issues/new?template=works-on-my-mac.yml). Thank you!

## Fewer night wakes

This is a note for readers who want fewer wake-ups, not part of the tool. wifinap writes no power settings, needs no root, and does not stop the Mac from waking.

What it does is turn Wi-Fi and Bluetooth off before those wakes. On the Mac this was measured on (a MacBook Air with macOS 15.7.3), the power log showed 58 dark wakes in eight days, mostly hourly and 45 seconds long. During them, apps tried to reach the network, up to 949 attempts in one wake. Wi-Fi was off, switched by hand, and every attempt failed with "No network route".

Ways to reduce the wakes, from reading the system, the man page and third-party reports:

| Way | Effect | Cost | Rollback |
|---|---|---|---|
| Override of the `CoreSmartPowerNap` feature flag | Stopped the hourly `CSPNEvaluation` wakes here (see below). Others report the same on Sonoma 14 and macOS 26.1. | Needs root and a restart. Not documented or supported by Apple; an update may undo it. Side effects are unknown. | Delete the override file, restart |
| `pmset -a tcpkeepalive 0` | Others report it stops the two-hourly wakes of `mDNSResponder`. Probably no effect on the hourly ones (reports on Sonoma and macOS 26.1 saw them continue). Not tried here. | Needs root. May hurt Find My and connections kept alive in sleep. Not documented by Apple. | `pmset -a tcpkeepalive 1` |
| `pmset -a hibernatemode 25` | The kernel source shows it forces hibernation at every sleep on Apple silicon. Nobody has confirmed fewer wakes. Not tried here. | Needs root. Slower close and open, a memory image written at every sleep. | `pmset -a hibernatemode 3` |
| Location Services off (main switch) | No effect here: one night with the switch off had the same hourly wakes (see below). | Find My, Siri suggestions and every app that uses location stop working. Cannot be scheduled, only switched by hand. | Switch it back on; per-app permissions are kept |
| Time Machine automatic backups off, Contacts sync off | Less work in each wake, same number of wakes. Not tried here. | No automatic backups, no contacts sync | Switch them back on |

`powernap` and `womp` ("Wake for network access") were already `0` on this Mac and the wakes went on, so they do not help.

To set the feature flag override, copy `/System/Library/FeatureFlags/Domain/powerd.plist` to `/Library/Preferences/FeatureFlags/Domain/powerd.plist` (owner `root:wheel`, mode `0644`), change `Enabled` under `CoreSmartPowerNap` to `false`, and restart. To take it back, delete that file and restart. This was tried on macOS 15.7.3 only.

**Result on this Mac (macOS 15.7.3, as of 4 December 2026).** `CSPNEvaluation` requests by `powerd` stopped once the override was set: 43 in the seven days before, none since. The hourly dark wakes did not stop. They come from the Always-On Processor (`AOP.OutboxNotEmpty spu_queue_overflow_ep40`) about every 65 minutes. Behind endpoint 40 sits a sensor device named `cma`, read by `locationd`, and in the wake `locationd` empties its motion data buffer. That a full buffer is what triggers the wake is a guess. Turning Location Services off did not stop them: in a night with the main switch off, all seven dark wakes in eight hours came from endpoint 40, about every 65 minutes, and `locationd` kept writing motion samples in each of them.

No known switch (Power Nap, the flag, Location Services) stops these wakes. wifinap does not either, but it makes sure Wi-Fi and Bluetooth are off while they happen.

## How it works

The event table and the format of the remembered state are in [docs/design.md](docs/design.md). The reasons behind the larger choices are in [docs/adr](docs/adr).

## Contributing

New here? Ideas, questions and a quick "works on my setup" are all welcome. Here's how: [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE).
