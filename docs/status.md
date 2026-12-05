# What `wifinap status` shows

[Back to the README](../README.md)

`wifinap status` prints one `key: value` line per item, an empty line, then the last ten log lines of the past 24 hours. It exits with 0 even when the service is not running.

| Line | Values |
|---|---|
| `version` | the version of the `wifinap` program you ran, for example `0.1.0-beta.1`, or `unknown` when that program carries no embedded `Info.plist`. `wifinap --version` prints the same value. It is the program you called, not necessarily the running service: after `brew upgrade` the service keeps running the old program until you run `wifinap install` again |
| `service` | `running` (a service holds the lock, also one started by hand with `wifinap run`) or `not running` |
| `lid` | `open`, `closed` or `unknown` |
| `wifi`, `bluetooth` | `on`, `off`, `missing` (no module, or no control function) or `unreadable`; see the notes below for what can follow in brackets |
| `saved` | `none`; `active since <time>, open audio entries: <n>` while the lid is closed; `inactive since <time>, …` after a restore while sound entries are still waiting (entries that expire after ten minutes stay until the next lid close); `unreadable (…)` for a damaged file or one from another version |
| `paused` | `no`, `until <time>` or `until resume` |
| `exemptClamshell`, `keepMuted`, `onlyOnBattery` | the options |

## Notes on the lines

### Bluetooth

When Bluetooth reads `missing`, the line says why. `bluetooth: missing (control function not found)` means the system no longer offers the private function wifinap uses to switch Bluetooth, so wifinap leaves Bluetooth alone; Wi-Fi and sound are still switched. `bluetooth: missing (unexpected answer from control function)` means the function exists but answered something wifinap does not know. In both cases, please open an issue with your macOS version.

When macOS has refused wifinap access to Bluetooth, the line reads `bluetooth: not authorized (denied)` (or `restricted`), followed by the place to allow it: System Settings > Privacy & Security > Bluetooth. wifinap then leaves Bluetooth alone; Wi-Fi and sound are still switched.

### Wi-Fi

The `wifi` line carries a note in brackets in two cases. `wifi: on (switching needs an administrator password)` means a system policy asks for an administrator password to switch Wi-Fi, so wifinap cannot switch it. `wifi: off (last switch failed: <domain> <code>)` names the error of the last Wi-Fi switch attempt in the log of the past 24 hours, if that attempt failed. A later attempt that worked clears it. Both notes can appear together.

## If Wi-Fi or Bluetooth stay off after you open the lid

1. Switch the radio on yourself: Wi-Fi in the menu bar or in Control Center, Bluetooth in Control Center or System Settings. wifinap never switches anything off while restoring, so what you switched on stays on (see [hand switching](limits.md)).
2. Run `wifinap status`. `service:` should say `running`. `saved:` says `none` when nothing is remembered, `active since <time>` when a lid close is remembered and not yet restored, and `inactive since <time>, open audio entries: n` when the radios are back and only sound is still waiting. `unreadable (…)` means the file is damaged or from another version and cannot be restored from. The table above lists every form. The `wifi` and `bluetooth` lines can carry a note (see above), and the last log lines show what wifinap switched and when.
3. Run `wifinap uninstall`. It stops the service, restores what is remembered, then removes the LaunchAgent and the remembered state. It never switches anything off. If nothing readable was remembered, there is nothing to restore and the radios stay as they are: switch them on by hand as in step 1. Install again with `wifinap install` when you want wifinap back.

## Times and the log

All times in `status` are in your local time with the offset, for example `2026-11-30T01:53:20+0100`. This holds for `saved:` and `paused:`; the log lines keep the format of `log show`.

If the log of the past 24 hours holds no line of wifinap, the log part reads `(no protocol lines in the last 24 hours)`.

The log lines come from `/usr/bin/log show` for the subsystem `net.muellerei.wifinap`. If your account is not allowed to read them, `status` shows everything else and prints the command to run with `sudo`. The same lines are available by hand:

```bash
/usr/bin/log show --predicate 'subsystem == "net.muellerei.wifinap"' --last 1h
```
