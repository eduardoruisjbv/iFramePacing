# iFramePacing

A small macOS lab for measuring Metal presentation intervals. Compare three scheduling strategies in a self-contained animation, inspect the last 180 intervals and export raw timestamps as CSV. The moving bars and orbiting marker are drawn by a Metal shader.

**[Integration guide and review notes](Integration/README.md)** · FramePacingKit is a Swift package for cooperating renderers. The **Window preview…** button launches iFrameView, a separate app that schedules a local copy of a user-selected window. It adds delay and does not control the source renderer.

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

Each pass discards a warm-up of one target second. The target sample count is rate times duration. A slow run takes longer. All three methods use mach_wait_until and display synchronization. Variable load adds deterministic CPU preparation delays of zero to half a frame period. It simulates uneven work without burning CPU.

- **Relative** waits one interval from the previous frame start, then requests presentation as soon as rendering finishes.
- **Scheduled** reserves absolute presentation deadlines and asks Metal to [present at a host time](https://developer.apple.com/documentation/metal/mtlcommandbuffer/present(_:attime:)). It begins preparation up to 82% of a period early and skips stale deadlines. This can trade latency for consistency.

- **Aligned** uses the first positive presentation timestamp from warm-up as a phase reference. It requests presentation 21% of an interval before the intended refresh. Preparation starts 90% of a period early with variable load and 48% early with steady load. These are experimental settings. If no timestamp arrives, the original clock remains the reference.

Select a completed pass above the trace to inspect its last 180 intervals. The chart updates roughly ten times a second and clips very long intervals at the top. The table and CSV keep the full measurements.

Intervals use [MTLDrawable.presentedTime](https://developer.apple.com/documentation/metal/mtldrawable/presentedtime) in host seconds. FPS is the reciprocal of the average interval. Jitter is the population standard deviation in ms. P99 is the nearest-rank 99th percentile. Late intervals exceed 1.5 target periods. Missing counts measured attempts without a positive timestamp, including failures before submission. Skipped counts clock slots bypassed to recover from delays. Relative has no absolute slots. CSV deadline means frame start for Relative, requested presentation for Scheduled and intended refresh for Aligned.

**1% low** is the reciprocal of the mean of the longest 1% of intervals. **Worst** is the longest interval. **Queue** is the median elapsed time between the CPU stamp just before submitting the encoded frame and Metal's presentation timestamp, in milliseconds. This includes compositor scheduling. Check Queue alongside jitter, since smooth intervals can coexist with high delay. Non-monotonic presentation timestamps invalidate a pass.

The trace measures presentation timestamps reported by Metal, not physical panel scanout, GPU duration or input latency. The workload is synthetic. Use --reverse with --benchmark to reverse the pass order. Repeat runs under comparable conditions. Do not extrapolate results to other applications.

MIT licensed.

## Measurement integrity

This build limits the layer to two drawables to constrain queue depth. Each pass requires every measured attempt to have a positive, finite timestamp in strictly increasing order. A failed pass is flagged in the table instead of reporting FPS from a subset. Its raw samples remain available for diagnosis. Hiding, minimizing or moving the window to a different screen during a run interrupts the comparison. A partially covered window may still be considered visible by macOS.
