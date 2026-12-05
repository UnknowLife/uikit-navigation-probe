# UIKit Navigation Probe

Standalone UIKit simulator fixture. It tests a native tab bar controller with
four dummy tabs and a prominent action. The button placement comes from
UIKit's public `UITab.frame(in:)`; the test adds no tab-bar layout.

- `reference`: unmodified system rendering.
- `anchored`: the same non-interactive color overlay, with its normal lifecycle
  and hit-test checks enforced.
- `diagnostic-paint`: independent rendering sample, never an acceptance pass.
  It bypasses both lifecycle and hit-test gates, so interpret it alongside the
  settled trace and measured screenshot pixels.

The manually dispatched workflow runs only on the public repository's main
branch, using the standard `xcode-27` runner with one job capped at ten minutes.
The default is a single Light Mode device; the matrix requires three device
classes and both appearances. It creates no build or screenshot artifacts or
caches. At most three bounded synthetic PNG previews go to the workflow log.
There is no signing identity, external account integration or real user data.
The simulator build uses ad-hoc signing only.

For local operation on macOS with Xcode 27 and a compatible iOS simulator:
`bash ci-capture.sh /tmp/uikit-probe diagnosis`. Then run
`python3 report.py /tmp/uikit-probe diagnosis` with Pillow installed. Use
`matrix` consistently for the six appearance/device cases.

Pixel checks and synthetic hit identity do not prove physical taps, animations,
gestures, accessibility, or visibility under the keyboard and presentations.
A diagnostic run is not an app acceptance test.

## Accepted colors

The selected tab keeps Apple's own Liquid Glass capsule and uses a black icon and title in Light Mode, white in Dark Mode. The separate Plus uses the opposite foreground and background colors in the two modes. Apple's frame, not a hard-coded offset, determines its position.

This isolated visual runner does not substitute for app integration or interaction testing.
