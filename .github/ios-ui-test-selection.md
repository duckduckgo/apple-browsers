# iOS UI test selection

Classify new XCTest methods in [ios-ui-test-selection.json](ios-ui-test-selection.json).
The ordinary workflow runs the methods listed under `ordinary` on the devices
allowed by its existing test plans. The matrix job rejects unclassified test
methods before it starts a build.

## Enroll a migration test in nightly

1. Add the XCTest to the existing `UI Tests` target.
2. Add a `nightly` entry with its selector and the device families where the test
   should run. For a method in a class with ordinary tests, use `ClassName/testMethod`.

       {"selector": "AppLaunchUITests/testNewBehavior", "devices": ["iphone", "ipad"]}

   Use a class name alone when all of the class's methods belong to the nightly
   suite. A whole-class entry cannot share a class with ordinary selections.
3. Keep the nightly selector out of `ordinary`. The nightly devices come from
   this entry, so the iPad ordinary test plan needs no change for nightly tests.
   When renaming or deleting a listed method, update its selector in the same change.

The [nightly workflow](workflows/ios_ui_tests_nightly.yml) follows the iOS
end-to-end schedule at 04:00 UTC every day. It runs the specified devices in
production and internal modes. An empty `nightly` list skips the build, workers,
and report publication. This workflow does not change any Maestro flows.
