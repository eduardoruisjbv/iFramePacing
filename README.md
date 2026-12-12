# iFramePacing

A small macOS lab for measuring Metal presentation intervals. Compare two scheduling strategies in a self-contained animation, inspect the last 180 intervals and export raw timestamps as CSV. The moving bars and orbiting marker are drawn by a Metal shader.

This experiment controls only its own CAMetalLayer. It does not attach to games, change game files, request account credentials or send data anywhere. It is independent of Riot Games and Blizzard. No approval or performance improvement in a game is implied.

## Run locally

Use an Apple silicon Mac with macOS 26 or later and Xcode 26 or later selected.

```sh
zsh build.sh
open iFramePacing.app
```

The build runs deterministic timing tests and signs the app locally. Move the window to the display being evaluated and keep it visible. Choose the target rate and duration, then click **Compare**. For a fixed-refresh display, start with its refresh rate or an integer divisor. A target above refresh cannot show that many distinct frames per second.

For a visible 10-second-per-pass run that prints summary rows and exits, use either command.

```sh
iFramePacing.app/Contents/MacOS/iFramePacing --benchmark
iFramePacing.app/Contents/MacOS/iFramePacing --benchmark --steady
```

## What is measured

Each pass discards a warm-up of one target second. The target sample count is rate times duration. A slow run takes longer. Both methods use mach_wait_until and display synchronization. Variable load adds deterministic CPU preparation delays of zero to half a frame period. It simulates uneven work without burning CPU.

- **Relative** waits one interval from the previous frame start, then requests presentation as soon as rendering finishes.
- **Scheduled** reserves absolute presentation deadlines and asks Metal to [present at a host time](https://developer.apple.com/documentation/metal/mtlcommandbuffer/present(_:attime:)). It begins preparation up to 82% of a period early and skips stale deadlines. This can trade latency for consistency.

Intervals use [MTLDrawable.presentedTime](https://developer.apple.com/documentation/metal/mtldrawable/presentedtime) in host seconds. FPS is the reciprocal of the average interval. Jitter is the population standard deviation in ms. P99 is the nearest-rank 99th percentile. Late intervals exceed 1.5 target periods. Missing counts submitted samples without a positive presentation timestamp by the end of the pass. A skipped scheduling slot is not a submitted frame. CSV deadline means frame start for Relative and requested presentation for Scheduled.

The trace measures presentation timestamps reported by Metal, not physical panel scanout, GPU duration or input latency. The workload is synthetic and the order is fixed. Repeat runs under comparable conditions. Do not extrapolate results to other applications.

MIT licensed.
