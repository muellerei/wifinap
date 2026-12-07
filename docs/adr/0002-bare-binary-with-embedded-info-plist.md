# 0002: A bare program with a LaunchAgent, and an embedded Info.plist

The identifier named below, `net.muellerei.wifinap`, was replaced in 0.1.0-beta.2; see [ADR 0005](0005-identifier-on-a-domain-the-project-holds.md). The rest of this text stands as it was.

## Context

wifinap needs no window and no menu bar icon. It has to start at login, stay running, and be able to switch Bluetooth. The open question was whether a background program that is not an app bundle may do that.

Measured on macOS 15.7.3 with a small test program that switched Bluetooth through the same private function wifinap uses:

- From a terminal: switched off and on again, each call under 50 ms, no permission prompt.
- Loaded as a LaunchAgent (`launchctl bootstrap gui/<uid>`, parent process `launchd`): switched off and on again, no permission prompt, no hang. The first read took 3092 ms (a cold start), later calls under 10 ms.

One report points the other way. A published tool says that `blueutil` hangs forever when launched from a LaunchAgent, because macOS cannot show the Bluetooth permission prompt there. That did not show up with the direct call on 15.7.3. Under macOS 26, a different tool that switches Bluetooth the same way was reported to crash when its `Info.plist` lacks `NSBluetoothAlwaysUsageDescription`. A bare program has no `Info.plist`.

## Decision

wifinap is a single executable that `launchd` starts at login and keeps alive (`KeepAlive`, `LimitLoadToSessionType` `Aqua`). `wifinap install` writes the LaunchAgent plist with the absolute path of the running program and loads it.

An `Info.plist` is embedded in the executable (`-sectcreate __TEXT __info_plist`, from `Support/Info.plist`). It carries the bundle identifier `net.muellerei.wifinap` and a Bluetooth usage description. Two effects follow:

- It is the safeguard against the macOS 26 crash. Whether macOS 26 reads an embedded plist for this purpose is untested.
- The defaults domain of the program is the bundle identifier, so the options are visible with `defaults read net.muellerei.wifinap`. A test compares the identifier in the code with the one in the plist.

## Alternatives

- **An app bundle (`wifinap.app`).** The usual home for a login item with a menu bar icon, and it carries an `Info.plist` naturally. wifinap has no use for the icon. A bundle that others can download needs a Developer ID and notarization (an Apple developer account), otherwise Gatekeeper warns on first launch. A bare program is built from source, which is how it is distributed.

## Consequences

- Switching Bluetooth from a LaunchAgent works on 15.7.3 without a prompt. macOS 26 and 27 are untested, and the README says so.
- The first Bluetooth access of a fresh process is slow (3 s measured), so the service reads Bluetooth once at start.
- The linker flag is passed through `unsafeFlags`, which stops another package from depending on this one. There is no library use for it.
- macOS may report a new background item when the LaunchAgent loads for the first time.
- On Apple silicon the kernel ends a process whose program file is overwritten in place. `make install` copies to a new file and renames it over the old one.

## Addendum, 3 December 2026: the plist was not bound, and the permission is read

**The embedded `Info.plist` was not bound to the program.** The linker only embeds the file. `codesign -dvv` on a fresh build showed `Info.plist=not bound`, so the safeguard described above did less than this ADR said. Signing the program again with an ad hoc signature (`codesign --force -s -`) binds it: `codesign -dvv` then shows `Info.plist entries=` and `Identifier=net.muellerei.wifinap`. `make build` does this after `swift build -c release`, and CI fails if the line `Info.plist entries=` is missing or `Info.plist=not bound` is present.

- **Consequence:** an ad hoc signature gives the program the designated requirement `cdhash`, the hash of the code. Every new build is a different program to macOS, so a permission granted to one build does not carry over to the next. If macOS asks again after an update, the permission has to be given again.
- **Alternative: leave the program with the linker's own signature.** Rejected: the plist stays unbound, which is the case the safeguard was meant to cover.
- **Alternative: a Developer ID signature.** Rejected for the same reason as the app bundle above: it needs an Apple developer account, and wifinap is built from source.

**The Bluetooth permission is read, and only a refusal stops the switch.** Before every Bluetooth switch the service reads `CBManager.authorization`. It is a class property, so it creates no manager and opens no window. `denied` and `restricted` skip the Bluetooth switch (Wi-Fi and sound go on), the log says `bluetooth not authorized`, and `wifinap status` shows `bluetooth: not authorized (<value>)` with the place in System Settings. Read from a terminal on macOS 15.7.3 the value was `allowedAlways`.

- **Alternative: switch only on `allowedAlways`.** Rejected: on macOS 15.7.3 the private function switches Bluetooth without any grant, so a `notDetermined` value would keep wifinap from switching Bluetooth on a Mac where it works.
- **Still open:** what macOS 26 does with the embedded and bound plist is not measured. Only a Mac running macOS 26 can show it.
