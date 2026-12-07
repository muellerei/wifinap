# Design

How wifinap decides what to switch, and what it keeps on disk. The reasons for the larger choices are in [adr](adr).

## Parts

| Part | What it holds |
|---|---|
| `WifinapCore` | Plain values and functions, no system calls: the events, `decide`, the saved state, the option names, the text of `status`. This is where the tests live that need no Mac to do anything. |
| `WifinapSystem` | The adapters (lid, displays, power notifications, Wi-Fi, Bluetooth, sound, log, lock file, LaunchAgent) and `RunService`, which feeds events to `decide` and carries out the actions. |
| `wifinap` | The command line: `run`, `install`, `uninstall`, `status`, `config`, `pause`, `resume`. |
| `SleepTracker` (in `WifinapCore`) | The sleep record: a plain state machine that turns raw power and clamshell messages plus the readings of the wake into sleep phases. No system access; `RunService` reads the values and stores what it returns. |
| `wifinap-probe` | A program for checking the adapters on a real Mac. Built, never installed. |

For every event, `RunService` reads the current situation from the system, asks `decide` for a list of actions, and runs them one after another on a queue. Events that arrive meanwhile wait their turn. The queue also carries work that is not a power event: the periodic check for a radio switched on by hand (see [Hand switching](#hand-switching)). Every call that can block (radios, files, sound) runs on a helper thread with a time limit, so the thread that receives the power notifications does not wait for them. Short registry and settings reads (lid state, options, pause, power source) run directly on that thread; the power source is read at every event. The system gets its confirmation of sleep after 2 s at the latest.

## What `decide` sees

| Input | Where it comes from |
|---|---|
| lid closed | `AppleClamshellState` of `IOPMrootDomain`, read at the event, not taken from the message |
| causes sleep | `AppleClamshellCausesSleep`: `false` while the Mac stays awake with the lid closed (external display) |
| awake | `true` at start. `false` after `WillSleep`, `true` again at `HasPoweredOn` |
| audio available | Bit `0x4` of `System Capabilities` of `IOPMrootDomain`. Measured on macOS 15.7.3: 9 in a dark wake and in the lid-open message of a real wake, 15 when fully awake. If the value cannot be read, audio counts as available. |
| external displays | Online displays that are not built in. With a display and the lid closed, the built-in one is absent from the list. |
| power source | `IOPSGetProvidingPowerSourceType`; mains means `kIOPMACPowerKey`, unreadable counts as battery. Read only with `onlyOnBattery`. |
| options | `exemptClamshell`, `keepMuted` and `onlyOnBattery`, read anew at every event |
| pause | `pausedUntil` in the defaults, read at every event and compared with the clock. A pause is active until its date, or until `resume`. |
| saved state | The copy in memory, which leads; the file follows it |
| current radios and sound | Radios are read at a lid close, at start (also with the lid open) and at `WillSleep` with the lid closed. Sound is read when a close needs it, and when open sound entries exist. |
| Bluetooth permission | `CBManager.authorization`, read before each Bluetooth switch, not an input of `decide`: `denied` and `restricted` skip the switch (log `bluetooth not authorized: <value>, on skipped` or `off skipped`), every other value, also `notDetermined`, switches. Also read once at start and logged (`bluetooth authorization: <value>`). |

## Events

| Event | Source | Decision |
|---|---|---|
| lid closed | Interest notification of `IOPMrootDomain`, message `0xe0034100`, bit 0 set; bit 1 is `causesSleep` | Held back for 300 ms. If the lid opens in that time, or `WillSleep` arrives, the held message is dropped. Then: an active saved state means nothing happens (a repeated message). So does `onlyOnBattery` on mains power, and so does an active pause. `exemptClamshell` with an external display and `causesSleep` false means nothing happens. Otherwise: close. |
| `CanSystemSleep` (`0xe0000270`) | `IORegisterForSystemPower` | Acknowledged at once. Nothing else. |
| `WillSleep` (`0xe0000280`) | `IORegisterForSystemPower` | Sets awake to false and stops the hand-switch check. Lid closed per the registry and no active saved state: close, also with `exemptClamshell` (the Mac sleeps anyway, and this catches a missed lid message). With `onlyOnBattery` on mains power, or during a pause, nothing: so after the adapter is pulled with the lid closed, this is where the close happens. Lid open: nothing. The system is told it may sleep as soon as the queue is empty, and after 2 s at the latest. |
| lid opened | Same notification, bit 0 clear | Restore if awake is true, or if audio is available (full capabilities mean the Mac never went to sleep). Otherwise nothing: in a real wake the message comes before the Mac is up (reduced capabilities, no audio), and `HasPoweredOn` follows. |
| `HasPoweredOn` (`0xe0000300`) | `IORegisterForSystemPower` | Sets awake to true. Lid open per the registry: restore. Lid closed (dark wake, or a full wake by notification): nothing. Not acknowledged; no acknowledgement is needed. |
| started | `wifinap run` begins | Takes the single-instance lock, then copies the options and the pause from the defaults domain of the identifier of 0.1.0-beta.1 where the current domain has none and deletes that domain (only after the lock, so no service of the old version still reads it; see [ADR 0005](adr/0005-identifier-on-a-domain-the-project-holds.md)). Reads Bluetooth once to get past its cold start (and reads and logs the Bluetooth permission), then reads both radios (whatever the lid state) and: lid closed gives the same check as for a lid close (so `onlyOnBattery` and a pause apply), using `causesSleep` from the registry; lid open gives restore. |
| sound output added | CoreAudio device list | Only without an active saved state. The device has an open sound entry: put its sound back, and delete the state if nothing is left open. |
| uninstall | `wifinap uninstall` | Restores everything remembered, regardless of the lid and of a pause, and deletes the state. Switches nothing off. |
| hand-switch check | A timer inside the service, see [Hand switching](#hand-switching) | Reads both radios and may mark one as taken over. No other event. |

"Restore" does nothing without an active saved state. Every restore path ignores `onlyOnBattery` and a pause: they only keep the close from happening.

## Close

The actions, in this order:

1. `save`: the new active state (below), written before anything is switched.
2. `muteAll`, when audio is available. Every physical output device is muted; where a device has no mute switch its volume goes to 0. Virtual and aggregate devices are not touched and not remembered. With `keepMuted` the sound is still muted, but its old values are not remembered. In a dark wake audio is unavailable, so sound is skipped and the log says so.
3. `setWiFi(false)`.
4. `setBluetooth(false)`.

Both switches always follow, also for a radio that read as off or unreadable. After each switch the radio is read back and the result is logged.

Sound goes before Bluetooth: a Bluetooth headphone that disappears makes the speakers the default output, and they have to be muted already.

## Restore

With an active saved state:

1. `setWiFi(true)` if Wi-Fi was on. If it does not read back as on, one more attempt after 2 s. The second attempt is skipped when a sleep request arrives meanwhile.
2. `setBluetooth(true)` if Bluetooth was on. Each attempt polls the state every 50 ms for up to 2 s, and a second attempt follows after 2 s if the first did not show "on" (a cold start can take about 3 s). Restoring has no overall deadline.
3. `restoreAudio` for the open entries of devices that are present.
4. `finishRadios`: the state becomes inactive and the radio entries are removed.
5. `deleteSaved` if every open sound entry was restored.

Wi-Fi comes before Bluetooth so that a slow Bluetooth does not hold up the network. Nothing is ever switched off while restoring.

If `WillSleep` arrives while a restore runs, the rest of it is dropped ("restore cut short" in the log). If the state is still active at that point, the sleep switches off again, without a new `save`, every radio that is not marked as taken over by hand (`wasOn: false`) and mutes the sound, unless a pause is active or `onlyOnBattery` is set and the Mac is on mains; the same rule as for every other close then keeps the radios and the sound as they are. If `finishRadios` had already run, the state is inactive and the normal close runs with a fresh save. When that sleep mutes the sound again, the sound entries that an earlier step of the restore had marked as restored are marked open again and the file is written, so the next lid open puts them back.

The sleep is not held up for this. If a Bluetooth call of the restore is still running when the 2 s acknowledge timer fires, the Mac goes to sleep with the radios as they are, and the switch-off runs when the process gets time again, in the next wake. Bluetooth usually answers in about half a second, so this needs a Bluetooth call that hangs.

## Hand switching

In clamshell mode (lid closed, Mac awake) the user can switch a radio on by hand. Without a rule, the saved state still says `wasOn: true` for it. A radio the user switched on and later off again by hand would come back on at the restore.

- **When it runs.** Only while the Mac is awake, the lid is closed and the saved state is active. `WillSleep`, a restore and the end of the active state stop it. Asleep nothing runs, so it never wakes the Mac.
- **How often.** The first check comes 10 s after the close has finished, because a radio that wifinap just switched off can still read "on" for a moment. After that, every 10 s.
- **How.** Each check is a piece of work on the same queue as the events, so it never runs beside a close or a restore. Each radio read in the check has its own limit of 0.5 s (a normal read takes tens of milliseconds), so a hanging adapter cannot hold up a lid-open or wake that waits behind it for more than about 1 s; a read that misses the limit counts as "unreadable", and the next check follows after 10 s. It checks the conditions again, because it may have waited behind an event that changed them, and re-checks `awake` after the read.
- **The rule.** A radio counts as taken over when it reads "on", the saved state says `wasOn: true`, and it has read "off" since the close (`takeOver` in `WifinapCore`). The second part rules out a radio that still reads "on" because wifinap's own switch-off failed or was skipped. Only a clear "on" counts; "unreadable" and "missing" change nothing.
- **What is remembered.** Which radios were seen off lives in memory only (a read-back of "off" after wifinap's own switch-off, or an earlier check). A close resets it. After a restart of the service it is empty and fills again at the first check that reads "off".
- **The result.** The taken-over radio gets `wasOn: false`, the saved state is written, and the log says `wifi taken over by hand` or `bluetooth taken over by hand`. The restore then leaves that radio alone. A later `WillSleep` does not switch it off again: the state is still active, so `decide` returns nothing. The switch-off after a cut-short restore (see [Restore](#restore)) leaves it alone as well.
- **Not caught.** A radio switched on and off again between two checks.

## Time limits

| Call | Limit |
|---|---|
| Any single adapter call | 2 s |
| `muteAll`, all devices together | 300 ms |
| Wi-Fi off after `WillSleep` has arrived | 700 ms (2 s without a `WillSleep`) |
| Bluetooth off after `WillSleep` | 2 s minus 100 ms minus the time since the notification, but at least 900 ms (2 s without a `WillSleep`). The read of the Bluetooth permission before the switch (normally instant) counts against this, down to a floor of 100 ms for the switch itself. |
| Acknowledging `WillSleep` | 2 s, from a timer of its own |
| Hand-switch check | every 10 s, first check 10 s after the close has finished. Each radio read has a limit of 0.5 s. |

A call that runs over is logged and the next action goes ahead; the call finishes on its helper thread and a late result is logged. Bluetooth calls share one serial queue, so a hanging "off" ends before a later "on" starts.

## Saved state

`~/Library/Application Support/wifinap/state.json`, written to a temporary file next to it and renamed. The same folder holds `run.lock`, the single-instance lock (an `flock` on a file opened with `O_CLOEXEC`: it ends with the process and is not inherited). A second `wifinap run` prints `waiting for running instance` and waits instead of exiting, because launchd would restart an instance that exits.

```json
{
  "version": 1,
  "active": true,
  "savedAt": "2026-12-02T22:41:07Z",
  "restoredAt": null,
  "wifi": { "wasOn": true },
  "bluetooth": { "wasOn": null },
  "audio": [
    { "uid": "BuiltInSpeakerDevice", "muted": false, "volume": 0.1875, "restored": false }
  ]
}
```

| Field | Meaning |
|---|---|
| `active` | `true` from a close until the restore. Only an active state counts as "a close has run". |
| `savedAt`, `restoredAt` | When the state was written, and when the radios were restored (`null` before). |
| `wifi`, `bluetooth` | Absent when the module is missing. Otherwise `wasOn` is `true`, `false`, or `null` for "could not be read". Only `true` is ever switched on. |
| `audio` | One entry per physical output device: mute state, volume, and whether it has been put back. |

An audio entry is open while `restored` is `false` and the radios were restored at most ten minutes ago (or not yet). Older entries expire, so a headphone that shows up days later gets no stale value.

How the state moves:

| Now | Event | Next |
|---|---|---|
| none or inactive | close | active, new `savedAt`. Open sound entries of an old inactive state are dropped. |
| active | close, repeated lid message, `WillSleep` | unchanged |
| active | hand-switch check takes a radio over | still active, that radio's `wasOn` set to `false`, file written |
| active | restore cut short, sound muted again | still active, sound entries open again (`restored: false`), file written |
| active | restore | inactive, `restoredAt` set, radio entries removed, sound entries kept while open |
| inactive | sound output added, entry open | that entry restored; file deleted when none is open (expired entries stay until the next close) |
| any | uninstall | deleted |

A file that is not valid JSON, or has another `version` than 1, is logged as an error and treated like no state. It is left in place and the next close overwrites it. `wifinap status` shows `saved: unreadable`. If a write fails or times out, the service goes on with the state in memory.

## Sleep record

`wifinap status` shows the last long sleep and its unusual wakes (see [status](status.md#the-last-sleep)). The record behind it is separate from the switching: it only observes, and a fault in it must not change what is switched.

- **Tracker.** `SleepTracker` keeps its own state, "phase open" or not. It does not use the `awake` flag of `decide`, because that is already `false` at `WillSleep`, and after a `WillSleep` without real sleep (a delayed sleep, for example) `HasPoweredOn` comes only about 32 s later. A phase begins at `WillSleep` and ends when the lid opens, or at a `HasPoweredOn` with the lid open, or with the lid closed and the type `UserActivity Assertion`, or `HID Activity` without the word `lid` in the reason (a wake by the user with an external display). Other wakes with the lid closed leave the phase open, among them the short wake when the power adapter is plugged in with an external display and the one caused by closing the lid of a sleeping Mac.
- **Wakes.** At every power message and every clamshell message of an open phase the service reads `kern.waketime`, `kern.wakereason` and `"Wake Type"`. A `kern.waketime` different from the last one is a new wake. The same time with a real type replaces a stored `-` (the type can arrive a moment after the reason). The clamshell message is read before its 300 ms hold-back, because in a dark wake with the lid closed it is the only message that comes. That is how macOS behaves on the test Mac, not a documented promise. The wake that ends the phase, the lid opening, is removed again. At most 200 wakes are stored; the rest is only counted.
- **Judging.** `WakeKind` holds the list of usual wakes in one place, each rule with a comment on where it comes from. The verdict is worked out when `status` runs and is not stored, so a change to the list applies to old records.
- **File.** `sleep.json` next to `state.json`: the open phase and the last finished phase of three hours or more. It is a separate file because `state.json` has its own life (it is deleted after a restore) and a schema that the switching depends on. Writes go to a temporary file and are renamed. A phase under three hours is dropped, so a nap does not replace the night. A file that is not valid JSON or has another `version` shows as `last sleep: unreadable`, and is replaced at the next phase.
- **Start of the service.** An open phase found in the file is dropped when the Mac restarted since it began, or when the lid is open (or a wake that ends the sleep shows), because the end was missed while the service was not running. Otherwise it continues, marked incomplete. This runs in `wifinap run`, not in `RunService.init`, because `uninstall` also builds a `RunService` and only deletes the file.
- **Switching comes first.** Reading the three values is a few system calls on the main thread. Writing the file runs on its own serial queue that nobody waits for, so the record never delays an action of the queue or the confirmation of `WillSleep`. A read or write failure is logged once per phase and changes nothing else.
- **Raw messages.** The tracker gets the power and clamshell messages before any debouncing or acknowledging, and `decide` does not see them. The 300 ms hold-back belongs to switching, not to counting. The service has its own type for these messages and maps it onto the tracker's events, so the core stays free of IOKit and the power-event code does not depend on the tracker.

Why a file and not the system log: `status` would have to read the log, which an account without administrator rights often cannot do (`status` then shows `protocol lines unavailable`), and `log show` reaches back only 24 hours. Why a fixed list and not a learned pattern: a fixed list can be checked and explained, and a wake that is regular on another Mac shows there as unusual, with its reason, and can be added by an issue. Both can be undone by removing the tracker and the file.

## Options

Kept in the defaults domain `io.github.muellerei.wifinap` (the bundle identifier of the embedded `Info.plist`), unset keys read as `false`, read anew at every event. `wifinap config` sets only the true/false keys; the pause has its own commands. While the LaunchAgent plist of the identifier of 0.1.0-beta.1 is still installed, the service of that version may still run and read its own domain, so `config <key> <value>`, `pause` and `resume` write nothing and exit with 1, and `status` and `config` print a notice to run `wifinap install`. `wifinap install` unloads and removes that plist; `wifinap uninstall` unloads both labels before it takes the lock.

| Key | Effect in `decide` |
|---|---|
| `exemptClamshell` | A lid close with an external display and `causesSleep` false switches nothing. `WillSleep` with the lid closed still closes. |
| `keepMuted` | No sound values are remembered or restored. Closing still mutes. |
| `onlyOnBattery` | On mains power, a lid close, `WillSleep` and a start with the lid closed switch nothing. Restoring does not depend on the power source. |

The pause is the date `pausedUntil` in the same domain, compared with the clock at each event; there is no timer. A pause without a duration stores a date far in the future and ends with `wifinap resume`. While a pause is active, closing the lid, `WillSleep` and a start with the lid closed switch nothing off. Every restore path and `uninstall` ignore it. An expired pause is not cleaned up; `status` reads `paused: no`. `uninstall --purge` removes `pausedUntil` together with the options.

## Log

The service writes with `os.Logger` under the subsystem `io.github.muellerei.wifinap`. State changes are `notice`, failures are `error`, because the system does not keep lower levels. Values, times and error codes are public in the log. A line is cut at 256 bytes, the system's limit for dynamic content. `wifinap status` reads the last 24 hours with `/usr/bin/log show`; it also looks there for the last Wi-Fi switch attempt, and shows its error when that attempt failed; the attempt can lie before the printed tail. Times in `status` are local time with the offset.

Lines worth knowing when reading the log:

| Line | Meaning |
|---|---|
| `bluetooth warm-up read: <reading>` | The Bluetooth read at start, done once to get past the cold start. The permission read follows as `bluetooth authorization: <value>`. |
| `bluetooth not authorized: <value>, on skipped` or `off skipped` | The Bluetooth permission is refused (`denied` or `restricted`), so this switch did not run. |
| `<radio> state unknown at lid close, left off` | A radio could not be read at the close. It stays off, and the restore does not switch it on. |
| `wifi taken over by hand`, `bluetooth taken over by hand` | The hand-switch check marked the radio as taken over. |
| `unusual wake: <type> (<reason>)` | The sleep record found an unusual wake. At most three per sleep, then `further unusual wakes in this sleep are not logged`. Type comes first, so the 256-byte cut of a line takes at most the end of the reason. |
| `wake with the lid closed did not end the sleep: <type> (<reason>)` | A wake with the lid closed of a kind the tracker does not know. It is a `notice`, not `info`, because the system does not keep `info` lines and `status` reads the log without `--info`. |
| `sleep record dropped: <reason>` | At the start of the service an open sleep in the file could not be trusted: the Mac restarted since it began, or the sleep ended while the service was not running. |
| `wake time not readable, the sleep record is incomplete` | The wake time could not be read; the sleep shows `incomplete`. |
