# 0003: Switch Bluetooth with the private IOBluetooth function, loaded at run time

## Context

macOS has no documented call to switch the Bluetooth controller off and on. The public CoreBluetooth interface reads the state and handles authorization, and by the reports found it has no call to power the controller (not verified further). The functions `IOBluetoothPreferenceGetControllerPowerState` and `IOBluetoothPreferenceSetControllerPowerState` are exported by `IOBluetooth.framework` without a header. `blueutil`, Bluesnooze and LidGuard all use them.

Reports and measurements about them:

- The set call can fail without a message, so every switch has to be read back (reports for Bluesnooze on macOS 12 to 14).
- On macOS 15.7.3 the controller applies a change asynchronously. Reading back right after the call still shows the old state, and a process that ends within 50 ms never delivers the change. Switch-off took about 70 to 150 ms and switch-on 450 to 550 ms until the read-back matched.
- The first call in a fresh process took 3092 ms once as a LaunchAgent (cold start).
- A function that is missing or answers with anything but 0 or 1 is possible after a macOS update.

## Decision

wifinap loads the two functions with `dlopen` and `dlsym` from `IOBluetooth.framework` at run time and calls them itself. Every call runs on one serial queue with a time limit. A call that hangs ends there, reads report `unreadable`, and a later "on" runs after it, so the end state is right. After each switch the state is read every 50 ms until it matches or the attempt's limit (2 s) runs out. Switching on gets a second attempt after 2 s. The service reads Bluetooth once at start to get past the cold start.

If either symbol is missing, or the read function answers with something other than 0 or 1, Bluetooth counts as `missing`. wifinap logs that, `wifinap status` shows `bluetooth: missing`, and Wi-Fi and sound are switched as before.

## Alternatives

- **Depend on `blueutil`.** It calls the same private function, so the risk stays, and it adds a Homebrew dependency and a process start per call. LidGuard's README reports that `blueutil` hangs when started from a LaunchAgent. That was not reproduced here, and `blueutil` itself was not run under `launchd`. The direct call did not hang in the same setting.
- **A public interface.** None is known.

## Consequences

- A macOS update can remove or change the functions without notice. Wi-Fi, sound, lid and sleep use public interfaces, so the exposure is limited to Bluetooth. The README names this as a limit.
- The probe (`wifinap-probe bluetooth read --get-symbol NAME`) can point the read function at a name that does not exist, which gave `missing` and exit 0 without a crash.
- Switch-off after a sleep request has a short budget: at least 0.9 s, otherwise what is left of the two seconds before the sleep acknowledgement. A switch that does not finish is logged and the sleep goes ahead.
