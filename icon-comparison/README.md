# Native iOS Alternate Icon A/B probe

No Expo, React Native, dependencies, signing secrets, or production app assets.
The two apps differ in icon packaging and test bundle IDs. Equivalent neutral
assets are generated from scratch: dark diamond primary and light circle
alternate. Both invoke the same public UIApplication API, using nil for the
primary and ProbeAlternate for the alternate. Xcode alone generates the icon
registrations. The Apple sample project and asset catalog descriptions are the
control references:
[Alternate icons](https://developer.apple.com/documentation/xcode/configuring-your-app-to-use-alternate-app-icons)
and [asset catalogs](https://developer.apple.com/documentation/xcode/configuring-your-app-icon).

## Automated run on Xcode 27.1 or 27.2

`IOS_RUNTIME=27.0 bash icon-comparison/run.sh "$PWD/icon-results"`

Use the same iOS 27.0 / iPhone Air simulator runtime under both Xcode versions
to distinguish compiler effects from changes to the OS. The script creates
and removes its own simulator. Both app builds produce Info.plist and
assetutil inventories; XCTest captures the real UIKit confirmation and
SpringBoard screenshots for each switch. The test checks the native callback,
the current name, and app relaunch. Screenshots require separate visual
inspection: a successful callback does not prove that the correct icon loaded.
An unsupported or failing simulator is not evidence that an iPhone fails.

For an additional control, build Apple's unmodified sample from the
Alternate Icons link above with the same Xcode and run its alternate switch
on the same OS. Record it separately; it is not vendored in this repo.

## Manual matrix on native iOS

For each app (and the Apple control) test Primary → Alternate → Primary twice.
Record Xcode and OS versions and take screenshots in the alert, on the
Home Screen and in App Library. Repeat for Standard, Dark, Clear and Tinted
with small and large icons. Record the first switch after clean install,
the second switch without restarting, and a switch after device restart.
Do not reset or manipulate SpringBoard caches between warm switches.

Interpretation:
- Composer fails, catalog works: isolate the SDK/OS combination; verify
  the catalog covers all intended variants before considering a migration.
- Both fail: investigate native environment/OS or its handling of alternate
  icons before changing production code.
- Both pass: the synthetic test did not reproduce; proceed with the exact
  installed production package and an update/cache comparison on iPhone.
