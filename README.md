<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/banner-dark.svg">
    <img src="docs/images/banner-light.svg" width="900" alt="wifinap: closing the lid switches Wi-Fi, Bluetooth and sound off, opening it puts back what was on">
  </picture>
</p>

<p align="center">
  <b>A closed Mac still wakes up at night, and apps try to reach the network while it does.</b><br>
  wifinap switches Wi-Fi and Bluetooth off while the lid is closed and puts back what was on.
</p>

<p align="center">
  <a href="https://github.com/muellerei/wifinap/actions/workflows/ci.yml"><img src="https://github.com/muellerei/wifinap/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/muellerei/wifinap/releases"><img src="https://img.shields.io/github/v/release/muellerei/wifinap?include_prereleases&style=flat-square" alt="Release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/muellerei/wifinap?style=flat-square" alt="MIT license"></a>
  <a href="#install"><img src="https://img.shields.io/badge/macOS-13%2B-blue?style=flat-square" alt="macOS 13+"></a>
  <a href="Package.swift"><img src="https://img.shields.io/badge/Swift-6-orange?style=flat-square" alt="Swift 6"></a>
</p>

Close the lid of your MacBook and wifinap switches Wi-Fi and Bluetooth off and mutes the sound. Open the lid and it puts back what was on before. Whatever you had switched off yourself stays off. It runs as a small background service in your user session. You do not operate it; `wifinap status` shows what it did.

The reason: a Mac with the lid closed is not always asleep. Now and then it wakes for a short while with the display off and the lid closed, to run maintenance and let apps reach the network (a dark wake). On the Mac this was measured on (a MacBook Air, macOS 15.7.3), the power log showed 58 dark wakes in eight days, mostly hourly and 45 seconds long, with up to 949 connection attempts in one wake.

![What wifinap does when the lid closes and opens: Wi-Fi and Bluetooth go off and the sound is muted; when the lid opens, what was on comes back, and a Bluetooth you had switched off yourself stays off](docs/images/lid.svg)

*Drawn, not recorded: an illustration of the sequence.*

> **Beta:** tried on one Mac so far; reports welcome. Would you try it? A short "works on my Mac" helps most, half-filled is fine: [the form](https://github.com/muellerei/wifinap/issues/new?template=works-on-my-mac.yml) takes a minute. Ideas and questions too: [CONTRIBUTING.md](CONTRIBUTING.md).

<p align="center">
  <a href="#install">Install</a> · <a href="#why">Why</a> · <a href="#how-it-differs">How it differs</a> · <a href="#what-it-does">What it does</a> · <a href="#options">Options</a> · <a href="#commands">Commands</a> · <a href="#what-it-can-reach">What it can reach</a> · <a href="#limits">Limits</a> · <a href="#tested-on">Tested on</a> · <a href="CHANGELOG.md">Changelog</a> · <a href="CONTRIBUTING.md">Contributing</a>
</p>

## Install

You need the Command Line Tools (`xcode-select --install`) with Swift 6; Xcode is not needed. wifinap targets macOS 13 or later and has been tried by hand on macOS 15.7.3 only (see [Tested on](#tested-on)).

With [Homebrew](https://brew.sh):

```bash
brew install muellerei/tap/wifinap
wifinap install
```

Homebrew builds it from source too, which took about a minute on the test Mac. `wifinap install` writes the LaunchAgent with the Homebrew path (`/opt/homebrew/bin/wifinap`), which stays valid across `brew upgrade`. After an upgrade, run `wifinap install` again so the service restarts with the new program. When you upgrade from `0.1.0-beta.1`, that step also moves the service to the new identifier: it removes the old LaunchAgent, and the service takes over your options at its next start.

Without Homebrew:

```bash
git clone https://github.com/muellerei/wifinap.git
cd wifinap
make install
```

It is built from source because there is no notarized binary: the build signs the program ad hoc, and macOS knows an ad hoc program by its code hash, which is what the Bluetooth permission hangs on ([Limits](#limits), [ADR 0002](docs/adr/0002-bare-binary-with-embedded-info-plist.md)).

`make install` copies the release binary into the `bin` folder under `PREFIX` (`~/.local` unless you set it) and runs `wifinap install`. That writes `~/Library/LaunchAgents/io.github.muellerei.wifinap.plist` and loads it, so the service starts at every login and launchd restarts it if it stops. macOS may mention a new background item once; that is the LaunchAgent. To use `wifinap` by name, put that `bin` folder on your `PATH`; the service itself does not need it. Running `make install` again updates the program.

### Check that it runs

```bash
wifinap status
```

`service: running` means a wifinap service holds its lock. To see it work, close the lid, wait a moment, open it and run `wifinap status` again. This is a real run, shortened:

```text
$ wifinap status
version: 0.1.0-beta.2
service: running
lid: open
wifi: on
bluetooth: on
saved: none
paused: no
exemptClamshell: false
keepMuted: false
onlyOnBattery: false
```

<details>
<summary>The log lines</summary>

```text
2026-12-07 12:34:17.439 Df wifinap[35491:3314f2] [io.github.muellerei.wifinap:run] audio muted: 1 device(s)
2026-12-07 12:34:17.622 Df wifinap[35491:3314f2] [io.github.muellerei.wifinap:run] wifi off: read back off
2026-12-07 12:34:17.682 Df wifinap[35491:3314f2] [io.github.muellerei.wifinap:run] bluetooth off: read back off
2026-12-07 12:38:05.433 Df wifinap[35491:3314f2] [io.github.muellerei.wifinap:run] wifi on: read back on
2026-12-07 12:38:05.861 Df wifinap[35491:3314f2] [io.github.muellerei.wifinap:run] bluetooth on: read back on
2026-12-07 12:38:05.866 Df wifinap[35491:3314f2] [io.github.muellerei.wifinap:run] audio restored: 1 of 1 device(s)
```

</details>

After a sleep of three hours or more, `status` also shows the last one, with the wakes that were not the usual kind. This is an invented example, not a real run:

```text
last sleep: 2026-01-14T23:40:12+0100 to 2026-01-15T07:05:51+0100 (7 h 26 min), wakes: 7, unusual: 1
unusual wake: 2026-01-15T06:31:08+0100 Notification (AOP.OutboxNotEmpty spu_queue_overflow_ep40)
```

The lines come right after `paused:`. Before the first long sleep, the line reads `last sleep: none recorded`. What "unusual" means is in [docs/status.md](docs/status.md#the-last-sleep).

## Why

During those wakes apps try to get online. In the measurement above Wi-Fi was off, switched by hand before closing the lid, and every attempt failed with "No network route". wifinap does that switch-off for you, for Bluetooth too, and puts everything back when you open the lid. It also mutes every physical sound output while the lid is closed.

![One night from 23:00 to 07:00 with the lid closed: a short wake about every hour, Wi-Fi and Bluetooth off all night, apps finding no network route in each wake, and both radios on again when the lid opens](docs/images/night.svg)

*Drawn, not recorded: an illustration of a night as measured.*

It does not stop the Mac from waking: Power Nap off, a feature flag override and Location Services off all left the hourly wakes in place. What was tried is in [Fewer night wakes](#fewer-night-wakes).

**Built to be safe**

- **The memory goes to disk first.** What was on is written before anything is switched, so it survives a crash and a restart. A second lid close without an open in between does not overwrite it. Tried on the Mac: the service was killed with `kill -9` one second after the lid closed, launchd restarted it, and everything came back when the lid opened.
- **Never holds up sleep.** wifinap confirms the system's sleep request within two seconds, even if Bluetooth does not answer. Calls that can block (radios, files, sound) run with a time limit on helper threads. Measured: Bluetooth off took about 50 ms, 0.73 s with a headphone connected.
- **Reads every radio back.** Each switch is checked and the result goes to the system log, so `wifinap status` can show what happened.
- **Quiet in a wake with the lid closed.** Maintenance wakes and notification wakes switch nothing on.
- **No administrator rights, no network connections, no packages to install.** See [What it can reach](#what-it-can-reach).

## How it differs

Several tools do part of this. As of December 2026, from reading their code: a map, not a ranking. A cell says what an approach usually does (✓ does it, "mostly" most do, "some" some do, – usually not), and a single tool can differ. Corrections are welcome.

| | SleepWatcher scripts | Menu bar apps | wifinap |
|---|---|---|---|
| Remembers what was on, puts back only that | – | some | ✓ |
| Memory survives a crash or a restart | – | some | ✓ |
| Wi-Fi switched as a radio | mostly | ✓ | ✓ |
| Bluetooth | some, needs blueutil | some | ✓ |
| Sound muted | – | – | ✓ |
| Clamshell with an external display | – | some | ✓ |
| Wakes with the lid closed switch nothing on | – | some | ✓ |
| No admin rights, no extra packages | – | some | ✓ built from source |

Behind the cells: some tools overwrite the memory at every sleep, one packaged SleepWatcher variant runs as root and switches the network service, which leaves the radio on. Scripts and several apps act only on sleep, so a Mac that stays awake with the lid closed is left alone. A script's wake hook does not run in a dark wake, since macOS sends no wake notification there. It does run in a full wake with the lid closed, for example one caused by a notification, and then switches everything on. Scripts get Bluetooth through [blueutil](https://github.com/toy/blueutil), installed separately; apps and wifinap use a private macOS function, and wifinap leaves Bluetooth alone if macOS removes it.

To check these differences on your own Mac, see [Check it yourself](docs/testing.md#check-it-yourself).

**When something else fits.** If all you want is Bluetooth off while the Mac sleeps, [Bluesnooze](https://github.com/odlp/bluesnooze) is a small menu bar app that many people use. [LidGuard](https://github.com/adipascu/LidGuard) is a menu bar app that switches Wi-Fi and Bluetooth off on battery and puts them back. And if you already run a [SleepWatcher](https://www.bernhard-baehr.de/) script, with [blueutil](https://github.com/toy/blueutil) for Bluetooth, it does the basic job with tools you know.

## What it does

When the lid closes, in this order:

1. It remembers whether Wi-Fi and Bluetooth were on, and the mute state and volume of each sound output.
2. It mutes every physical sound output. Virtual and aggregate devices (BlackHole, conferencing software) are left alone. Sound goes before Bluetooth because a Bluetooth headphone that disappears makes the speakers the output.
3. It switches Wi-Fi off, then Bluetooth.
4. It reads each radio back and writes the result to the system log.

When the lid opens, it switches on only what was on before, and puts the mute state and volume of each output back. It never switches anything off while restoring. macOS reconnects to your network and to your Bluetooth devices by itself; wifinap stores no network names and no list of paired devices. A Bluetooth headphone that was the output is gone once Bluetooth goes off; a headphone that reconnects within ten minutes after the restore gets its sound back. macOS does not always reconnect a headphone that was switched off on its own, with or without wifinap. If it does not come back, connect it in the Bluetooth menu.

**Clamshell mode** (lid closed, external display attached, the Mac stays awake) works too:

- wifinap switches at the close. If that close was missed or left alone (`exemptClamshell`), it switches when the sleep notification arrives instead. The macOS signal for whether closing the lid puts the Mac to sleep does not predict it: on battery it read "no sleep", and the Mac slept 75 ms later.
- `exemptClamshell` leaves the awake case alone.
- Switching Wi-Fi or Bluetooth on by hand wins: wifinap notices within about 10 seconds and does not switch that radio on again, or off, when the lid opens. Details in [Limits](docs/limits.md).

## What it does not do

- It does not react to sleep with the lid open. Closing the lid is the trigger; if the Mac goes to idle sleep with the lid open, nothing is switched. (Sleep with the lid already closed counts as closing.) The same holds when another app puts the Mac to sleep: on the test Mac, AlDente Pro 1.40.2 did so seven times in two days, twice after the lid had been open again for a second. `pmset -g log | grep "Software Sleep pid="` shows which process asked for sleep.
- It does not stop the Mac from waking up at night. See [Fewer night wakes](#fewer-night-wakes).
- It does not show battery use. The last sleep in `status` counts wakes; it does not measure what they cost.
- It does not show who asked for a sleep or a wake. A sleep that another app asks for (`Software Sleep`) and the sender of a full wake stay in `pmset -g log`; `status` shows the type and the reason of a wake only.
- It has no menu bar icon and no window.

## Options

```bash
wifinap config                      # show all options
wifinap config keepMuted            # show one
wifinap config keepMuted true       # set one
```

Values are `true` or `false`. A change takes effect at the next lid event; the service does not need a restart. While the LaunchAgent of the old identifier is still installed (after `brew upgrade`, before `wifinap install`), `config <key> <value>`, `pause` and `resume` change nothing and exit with 1; `config` prints the values and a notice on stderr. The options live in the defaults domain `io.github.muellerei.wifinap`, so `defaults read io.github.muellerei.wifinap` shows them once one has been set.

| Option | Default | Effect |
|---|---|---|
| `exemptClamshell` | `false` | With an external display attached and the Mac staying awake with the lid closed, closing the lid switches nothing. If the Mac then goes to sleep with the lid closed (you unplug the power adapter, or it idles), wifinap switches everything off at that point. |
| `keepMuted` | `false` | Opening the lid leaves the sound as it is. Closing the lid still mutes; wifinap just does not remember the old values. |
| `onlyOnBattery` | `false` | On mains power, closing the lid, going to sleep with the lid closed and a start with the lid closed switch nothing. Restoring does not depend on the power source. A power source that cannot be read counts as battery. |

### Pause

`wifinap pause [30m|2h|1d]` leaves the radios alone for that long, or until `wifinap resume` when you give no duration. A duration is a whole number from 1 to 9999 followed by `m`, `h` or `d`. Restoring on wake and `wifinap uninstall` always run, so a pause never leaves the radios off after you open the lid. `wifinap status` shows `paused: no`, `until <time>` or `until resume`; a pause that ran out needs no clean-up.

## Commands

| Command | What it does |
|---|---|
| `wifinap install` | Writes the LaunchAgent and loads it. `make install` runs it. |
| `wifinap uninstall [--purge]` | Stops the service and restores what is remembered, then removes the LaunchAgent (also the one of 0.1.0-beta.1, if still there), the remembered state and the sleep record. `--purge` also removes the options and a pause. |
| `wifinap status` | Shows version, service, radios, saved state, the last long sleep and the recent log. |
| `wifinap --version` | Prints the version of the program, for example `wifinap 0.1.0-beta.2`. |
| `wifinap config [<option> [true\|false]]` | Shows all options, shows one, or sets one. |
| `wifinap pause [30m\|2h\|1d]` | Leaves the radios alone for a while, or until `resume`. |
| `wifinap resume` | Ends a pause. |
| `wifinap run` | Runs the service itself. The LaunchAgent starts it, so you normally never type it. |

`wifinap` with no command, or with one it does not know, prints the list on stderr and exits with code 2. So does a command other than `run` that gets arguments it does not take, or an unknown option or value for `config` or a bad duration for `pause`; nothing is written then.

## Status

`wifinap status` prints one `key: value` line per item (the key `last sleep` has a space in it, and `unusual wake` can appear several times), then the last ten log lines of the past 24 hours, and exits with 0 even when the service is not running. What each line can say, including `bluetooth: missing`, `not authorized` and the notes on `wifi`, is in [docs/status.md](docs/status.md). The log lines are also available by hand:

```bash
/usr/bin/log show --predicate 'subsystem == "io.github.muellerei.wifinap"' --last 1h
```

## Uninstall

```bash
wifinap uninstall
```

It restores what is remembered and removes the LaunchAgent (also the one of 0.1.0-beta.1, if still there), the remembered state and the sleep record. `--purge` also removes the options and a pause. The program file stays in the `bin` folder under `PREFIX`; delete it there if you want it gone. With Homebrew, run `wifinap uninstall` first and `brew uninstall wifinap` after it.

## What it can reach

- **Network:** nothing. The program has no network code and opens no connection.
- **Rights:** it runs as you, in your login session, and needs no administrator rights.
- **Files:** the saved state, the sleep record (`sleep.json`: start, end and the time, reason and type of each wake of the last sleep of three hours or more) and a lock file in `~/Library/Application Support/wifinap`, the LaunchAgent plist in `~/Library/LaunchAgents`, and the options and the pause (`pausedUntil`) in the defaults domain `io.github.muellerei.wifinap`. The saved state holds, per radio, whether it was on, and per physical sound output its device ID, mute state and volume. For a Bluetooth output that device ID is the hardware address of the device, and the file stays on your Mac. It holds no network names and no list of paired devices. A sound entry is done once its sound is put back; one that is not put back within ten minutes of the restore expires and stays in the file until the next lid close replaces it.
- **Log:** the system log, subsystem `io.github.muellerei.wifinap`: events, what was switched and the read-back result, error codes.
- **Programs it starts:** `/bin/launchctl` on install and uninstall, `/usr/bin/log` for `wifinap status`.
- **Bluetooth:** there is no public call to switch the Bluetooth controller. wifinap looks up a private function that IOBluetooth exports and calls it. If a macOS update removes it, wifinap leaves Bluetooth alone and says so. It also reads the Bluetooth permission macOS holds for it (`CBManager.authorization`, a class property: no window, no Bluetooth scan). It reads the power source at every event (for `onlyOnBattery`), and every 10 seconds in clamshell mode it reads the state of the radios. For the sleep record it reads the time and reason of the last wake (`kern.waketime`, `kern.wakereason`), the wake type macOS reports, and the boot time (`kern.boottime`); all of these are read-only. See [Limits](#limits) and [ADR 0003](docs/adr/0003-private-bluetooth-call-via-dlsym.md).

## Limits

- **Tried by hand on macOS 15.7.3 only.** CI builds and tests on macOS 15 and 26; see [Tested on](#tested-on).
- **Bluetooth uses a private macOS function.** A macOS update can remove it. Then wifinap logs it and `wifinap status` shows `bluetooth: missing`; Wi-Fi and sound keep working.
- **Clamshell mode:** with an external display, a Bluetooth mouse or keyboard is off until Bluetooth is on again (open the lid or switch it on yourself).
- **Tools that keep a closed Mac awake** (`pmset disablesleep 1`, as used to let an agent keep working with the lid closed): without an external display, wifinap still switches Wi-Fi and Bluetooth off when the lid closes, so the work loses the network. Run `wifinap pause` for that time.
- **Battery savings are not shown.** A rough comparison of nights, made for another question (a feature flag), was not reliable, because the battery gauge jumped.

All limits, with details: [docs/limits.md](docs/limits.md).

## Tested on

wifinap has been tried by hand on the setup below and on no other. It most likely runs on other macOS versions and Macs too: it targets macOS 13 or later, and CI builds and tests it on macOS 15 (Apple silicon and Intel) and macOS 26. macOS 13 and 14 have not been built or run. A CI run catches compile and test errors, not hardware faults, so "most likely" is as far as I can go.

If you want to test it on your Mac, [docs/testing.md](docs/testing.md#check-it-yourself) has three short runs you can repeat.

| Mac | macOS | Date | What was tried |
|---|---|---|---|
| MacBook Air, Apple silicon | 15.7.3 | 3 December 2026 | Lid close and open on battery and in clamshell mode with an external display; Bluetooth headphones; `onlyOnBattery`; `pause` and `resume`; a crash right after the lid closed; taking over Bluetooth by hand in clamshell mode |

The gaps are macOS 13, 14, 26 and 27, Intel Macs and other MacBooks, and every one of them would help. The [form](https://github.com/muellerei/wifinap/issues/new?template=works-on-my-mac.yml) asks for the Mac model, the macOS version and the output of `wifinap status`. Thank you!

## Fewer night wakes

wifinap does not stop the wakes; it makes sure Wi-Fi and Bluetooth are off while they happen. The ways to reduce them, what each costs, and what they did on the test Mac (the feature flag stopped one kind of wake, the hourly ones from the Always-On Processor went on) are in [docs/night-wakes.md](docs/night-wakes.md).

## How it works

The event table and the format of the remembered state are in [docs/design.md](docs/design.md). The reasons behind the larger choices are in [docs/adr](docs/adr). The platform facts it rests on, with their sources, are in [docs/macos.md](docs/macos.md), and how it is tested is in [docs/testing.md](docs/testing.md).

## Contributing

New here? Ideas, questions and a quick "works on my setup" are all welcome. Here's how: [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE).
