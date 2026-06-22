# Desolarium

*Disable SwiftUI/system feature flags in specific apps.*

A macOS [Ammonia](https://github.com/CoreBedtime/ammonia) tweak that disables chosen feature flags — by default `SwiftUI/Solarium` — in whichever apps you point it at. Built for systems where the Solarium design is enabled globally and you want it off in a few apps. Default target: Finder.

## How it works

Feature flags are gated behind `os_feature_enabled(domain, feature)` → `_os_feature_enabled_impl()` in libSystem. That symbol isn't exported for normal linking and is called from inside the dyld shared cache, so interpose/fishhook can't reach it. Desolarium resolves it at runtime via `dlsym` (PAC-stripped) and **inline-patches its prologue** with an absolute branch to a hook that returns `false` for any configured flag. It loads before SwiftUI builds its UI, so the flag is forced off before it's cached. Both the 2-arg `impl` and 3-arg `simple` variants are hooked. The patch is copy-on-write, so it only affects the process it's loaded into.

There is **no in-process config, CLI, or notification system**. App targeting is done entirely by Ammonia's whitelist, and the flag list is a small array in the source.

## Targeting apps — the whitelist

Ammonia injects a tweak only into the processes listed in its `.whitelist` file (one executable name per line). `libDesolarium.dylib.whitelist` ships with:

```
Finder
```

To desolarize more apps, add their process (executable) names — one per line — and relaunch them:

```
Finder
Notes
System Settings
```

`libDesolarium.dylib.blacklist` lists a few sensitive processes as defense-in-depth; with a whitelist present it's effectively redundant, but it's kept to match convention and guard against an over-broad whitelist.

## What it disables

The `SwiftUI/Solarium` feature flag, hardcoded. Nothing to configure on the flag side — the only knob is which apps it applies to (the whitelist).

## Build & install

```sh
make
sudo make install
killall Finder        # relaunch each target app
```

`make install` copies the dylib, whitelist, and blacklist to `/var/ammonia/core/tweaks`.

## Safety

The patch bails on its own if the target function's prologue isn't trivially relocatable, naming the offending instruction via the unified log (`log stream --predicate 'eventMessage CONTAINS "Desolarium"'`). It only ever fires inside whitelisted apps and is copy-on-write per process.

## Notes

- Confirmed working on macOS 26 (Tahoe).
- Changing the whitelist or flag list takes effect when the target app is **relaunched**.
- The flag match is an exact `SwiftUI`/`Solarium` comparison.
- Expanded-toolbar styling is handled elsewhere (e.g. Brutalium).
