# Design

How wifinap decides what to switch, and what it keeps on disk. The reasons for the larger choices are in [adr](adr).

## Parts

| Part | What it holds |
|---|---|
| `WifinapCore` | Plain values and functions, no system calls: the events, `decide`, the saved state, the option names, the text of `status`. This is where the tests live that need no Mac to do anything. |
| `WifinapSystem` | The adapters (lid, displays, power notifications, Wi-Fi, Bluetooth, sound, log, lock file, LaunchAgent) and `RunService`, which feeds events to `decide` and carries out the actions. |
| `wifinap` | The command line: `run`, `install`, `uninstall`, `status`, `config`. |
| `wifinap-probe` | A program for checking the adapters on a real Mac. Built, never installed. |

For every event, `RunService` reads the current situation from the system, asks `decide` for a list of actions, and runs them one after another on a queue. Events that arrive meanwhile wait their turn. Every call that can block (radios, files, sound) runs on a helper thread with a time limit, so the thread that receives the power notifications never waits.

## What `decide` sees

| Input | Where it comes from |
|---|---|
| lid closed | `AppleClamshellState` of `IOPMrootDomain`, read at the event, not taken from the message |
| causes sleep | `AppleClamshellCausesSleep`: `false` while the Mac stays awake with the lid closed (external display) |
| awake | `true` at start. `false` after `WillSleep`, `true` again at `HasPoweredOn` |
| audio available | Bit `0x4` of `System Capabilities` of `IOPMrootDomain`. Measured on macOS 15.7.3: 9 in a dark wake and in the lid-open message of a real wake, 15 when fully awake. If the value cannot be read, audio counts as available. |
| external displays | Online displays that are not built in. With a display and the lid closed, the built-in one is absent from the list. |
| options | `exemptClamshell` and `keepMuted`, read anew at every event |
| saved state | The copy in memory, which leads; the file follows it |
| current radios and sound | Read only when a close needs them (and, for sound, when open sound entries exist) |

## Events

| Event | Source | Decision |
|---|---|---|
| lid closed | Interest notification of `IOPMrootDomain`, message `0xe0034100`, bit 0 set; bit 1 is `causesSleep` | Held back for 300 ms. If the lid opens in that time, or `WillSleep` arrives, the held message is dropped. Then: an active saved state means nothing happens (a repeated message). `exemptClamshell` with an external display and `causesSleep` false means nothing happens. Otherwise: close. |
| `CanSystemSleep` (`0xe0000270`) | `IORegisterForSystemPower` | Acknowledged at once. Nothing else. |
| `WillSleep` (`0xe0000280`) | `IORegisterForSystemPower` | Sets awake to false. Lid closed per the registry and no active saved state: close, also with `exemptClamshell` (the Mac sleeps anyway, and this catches a missed lid message). Lid open: nothing. The system is told it may sleep as soon as the queue is empty, and after 2 s at the latest. |
| lid opened | Same notification, bit 0 clear | Restore if awake is true, or if audio is available (full capabilities mean the Mac never went to sleep). Otherwise nothing: in a real wake the message comes before the Mac is up (reduced capabilities, no audio), and `HasPoweredOn` follows. |
| `HasPoweredOn` (`0xe0000300`) | `IORegisterForSystemPower` | Sets awake to true. Lid open per the registry: restore. Lid closed (dark wake, or a full wake by notification): nothing. Not acknowledged; no acknowledgement is needed. |
| started | `wifinap run` begins | Takes the single-instance lock, reads Bluetooth once to get past its cold start, then: lid closed gives the same check as for a lid close, using `causesSleep` from the registry; lid open gives restore. |
| sound output added | CoreAudio device list | Only without an active saved state. The device has an open sound entry: put its sound back, and delete the state if nothing is left open. |
| uninstall | `wifinap uninstall` | Restores everything remembered, regardless of the lid, and deletes the state. Switches nothing off. |

"Restore" does nothing without an active saved state.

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

If `WillSleep` arrives while a restore runs, the rest of it is dropped ("restore cut short" in the log). If the state is still active at that point, the sleep switches everything off again without a new `save`. If `finishRadios` had already run, the state is inactive and the normal close runs with a fresh save.

The sleep is not held up for this. If a Bluetooth call of the restore is still running when the 2 s acknowledge timer fires, the Mac goes to sleep with the radios as they are, and the switch-off runs when the process gets time again, in the next wake. Bluetooth usually answers in about half a second, so this needs a Bluetooth call that hangs.

## Time limits

| Call | Limit |
|---|---|
| Any single adapter call | 2 s |
| `muteAll`, all devices together | 300 ms |
| Wi-Fi off after `WillSleep` has arrived | 700 ms (2 s without a `WillSleep`) |
| Bluetooth off after `WillSleep` | 2 s minus 100 ms minus the time since the notification, but at least 900 ms (2 s without a `WillSleep`) |
| Acknowledging `WillSleep` | 2 s, from a timer of its own |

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
| active | restore | inactive, `restoredAt` set, radio entries removed, sound entries kept while open |
| inactive | sound output added, entry open | that entry restored; file deleted when none is open (expired entries stay until the next close) |
| any | uninstall | deleted |

A file that is not valid JSON, or has another `version` than 1, is logged as an error and treated like no state. It is left in place and the next close overwrites it. `wifinap status` shows `saved: unreadable`. If a write fails or times out, the service goes on with the state in memory.

## Options

Kept in the defaults domain `net.muellerei.wifinap` (the bundle identifier of the embedded `Info.plist`), unset keys read as `false`, read anew at every event.

| Key | Effect in `decide` |
|---|---|
| `exemptClamshell` | A lid close with an external display and `causesSleep` false switches nothing. `WillSleep` with the lid closed still closes. |
| `keepMuted` | No sound values are remembered or restored. Closing still mutes. |

## Log

The service writes with `os.Logger` under the subsystem `net.muellerei.wifinap`. State changes are `notice`, failures are `error`, because the system does not keep lower levels. Values, times and error codes are public in the log. A line is cut at 256 bytes, the system's limit for dynamic content. `wifinap status` reads the last 24 hours with `/usr/bin/log show`.
