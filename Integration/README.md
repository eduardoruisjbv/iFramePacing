# Renderer integration review

The [FramePacingKit](../Sources/FramePacingKit/Aligned.swift) Swift package exposes one pacer per Metal render loop. The [lab](../Renderer.swift) and [iFrameView](Viewer.swift) are separate executables that both compile against this module. The lab uses custom Metal shaders. The viewer renders Core Image textures into its own Metal surface.

## Native adoption by a renderer owner

Add the package in Xcode, link FramePacingKit and import it in your render loop. The loop below runs on a dedicated render thread. Supply the host's layer, queue, quit condition and encoder.

```swift
import Metal
import QuartzCore
import FramePacingKit

func run(layer: CAMetalLayer, queue: MTLCommandQueue,
         running: () -> Bool,
         encode: (MTLCommandBuffer, MTLTexture) -> Void) {
    let pacer = AlignedPacer(fps: 60)
    while running() {
        autoreleasepool {
            let plan = pacer.next()
            plan.waitForStart()
            guard let surface = layer.nextDrawable(),
                  let buffer = queue.makeCommandBuffer() else { return }
            encode(buffer, surface.texture)
            pacer.present(surface, on: buffer, plan: plan)
            buffer.commit()
        }
    }
}
```

Keep layer sync enabled. Use one presentation call per drawable. Use a fresh pacer after a display change or resume. The host controls frame preparation, inputs and presentation. The package makes no system-wide changes. The public API takes an integer target from 1 through 480 FPS.

## External window test

1. Open **Window preview…** in iFramePacing. Keep both windows visible, preferably on separate displays.
2. For fullscreen play choose **League of Legends** or **World of Warcraft**, then **Start auto preview**. macOS may request Screen & System Audio Recording access. Grant access to the viewer in System Settings and reopen it if prompted. Start a practice match or switch back to the game. The viewer waits for the foreground game process, ignores the launcher, and selects a matching game window by process ID and bundle identifier. The process ID is resolved at runtime. No need to leave fullscreen. Switching away pauses the stream. When the process exits, arm the next session manually.

   For other sources choose **Manual window** and press **Choose window…** to use the macOS picker instead. Keep focus and input on the original window.
3. Compare **output FPS**, **repeats**, **skipped**, **missing** and **median age**. Press **Stop preview** to release the stream.

This is a local preview. It does not change the source game's frame rate, read game memory, change game files, automate controls or forward input. No audio, microphone, recording, file upload or network access. ScreenCaptureKit supplies the user-selected window as BGRA samples up to 1920 × 1080. The viewer keeps the newest sample and scales it into a 1280 × 720 render target. Protected, hidden or minimized sources may be unavailable. This path consumes additional resources.

Repeats count reuse of the same capture sample within one reporting window. Distinct samples can contain identical pixels. The preview never generates intermediate frames. Median age starts at sample receipt and ends at the reported Metal presentation timestamp. It excludes earlier capture delay and input processing. Neither this age nor output FPS measures source game performance. Missing timestamps invalidate the reporting interval.

## Reproducible test without a game

After building, run the following from the repository root.

```sh
iFramePacing.app/Contents/Helpers/iFrameView.app/Contents/MacOS/iFrameView --self-test
```

The viewer creates its own animated test window and uses ScreenCaptureKit's current-process window list. It selects only that fixture, prints rolling metrics and exits after about 12 seconds. No third-party window is selected. The source animation updates at about 30 Hz. The capture service may deliver samples at a different rate. The test fails if it receives fewer than five samples. Check the output for valid presentation timestamps separately.
