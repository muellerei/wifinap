# 0005: An identifier on a domain the project holds

## Context

The bundle identifier of `0.1.0-beta.1` was `net.muellerei.wifinap`. Reverse-domain notation is meant to rest on a domain the author holds, and `muellerei.net` is not one. The identifier is the root of several names: the LaunchAgent label and plist name, the defaults domain of the options, the log subsystem and the queue labels.

This is a decision of principle, not a repair. The old identifier worked and nothing about it was broken. The rule is to build only on names one holds, and it is cheapest to apply before more repositories and more installations carry an identifier.

## Decision

The identifier is `io.github.muellerei.wifinap`. It rests on the GitHub account the project lives under, which is the common prefix for every repository there. It is set once in the code (`bundleIdentifier`) and once in the embedded `Info.plist`; a test compares the two, and everything else derives from the constant. The old value stays as one constant (`legacyBundleIdentifier`) for the move.

Users notice it in three places: `defaults read`, `log show` and the plist name. That is why the change ships as its own version, `0.1.0-beta.2`, with a changelog entry.

## The move

A machine with the old installation moves by itself, as far as the program can reach:

- **Options.** `wifinap run` copies each option and the pause from the old defaults domain into the new one, then deletes the old domain. It does this after it holds the lock that keeps a single service running, so a service still running under the old label never loses the domain it reads. A value already set in the new domain wins. Running again changes nothing.
- **LaunchAgent.** `wifinap install` unloads the old label, deletes the old plist, then installs the new one. `wifinap uninstall` unloads both labels before it takes the lock and deletes both plists. Without that, a service under the old label would hold the lock, and `uninstall` would wait for it without end. This cleanup stays after the copy of the options is removed, because it costs two lines per command and protects anyone who never ran `install` under 0.1.x.
- **Between upgrade and `install`.** After `brew upgrade` the old service keeps running and reads the old domain. While the old plist is still there, `status` and `config` say so, and `config <key> <value>`, `pause` and `resume` refuse and exit with 1. A write into the new domain would be a confirmation of something the running service never sees; a write into the old one would keep serving the identifier that is going away. At the next login the old plist starts the new program, which copies the options; the notice stays until `wifinap install` has run.

The copy of the options is the only part that can go, in 0.2.0 at the earliest.

## Alternatives

- **Keep the old identifier.** It costs nothing today. It rests on a domain the project does not hold, and every further installation is one more machine that has to move later.
- **Read both log subsystems in `status`.** It would show the lines from before the move for the first day. That is code kept up to 0.2.0 for one day of history. The changelog gives the command for the old subsystem instead.
- **`tccutil reset` for the old identifier.** It would clear a possible second Bluetooth entry. It also resets a privacy setting, and wifinap does not do that unasked. On macOS 15.7.3 no second entry appeared (see Consequences).
- **A `service do` block or a `post_install` that runs `wifinap install` in the Homebrew formula.** `service do` adds a third label next to the one `wifinap install` writes. Whether `post_install` may bootstrap a LaunchAgent inside Homebrew's sandbox was not tried, and a package manager loading a LaunchAgent unasked would be a surprise. The caveats keep saying to run `wifinap install` after an upgrade; the refusal above catches the case where it is forgotten.

## Consequences

- After the upgrade, `wifinap install` is needed once. Until then the old service keeps running with the options it had.
- The log from before the move stays under the old subsystem. Measured on macOS 15.7.3 with a real installation: macOS keeps the Bluetooth permission by program path, so the move adds no second entry (it asks once more, as after every new build), and after `wifinap install` the background items list one entry, with the new identifier.
- Downgrading to a version before 0.1.0-beta.2 is not supported: that version installs the old label again next to a service that holds the lock. `wifinap uninstall` with the newer program comes first.
