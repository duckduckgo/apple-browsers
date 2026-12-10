# iOS UI test selection

Add new XCTest methods to the existing `UI Tests` target. After the build,
Xcode enumerates the compiled tests. Any method outside `standard` runs in the
migration nightly, including new methods in classes that already run in the
standard suite.

To run a method in the standard suite, add the method name under its class in
[`ios-ui-test-selection.json`](ios-ui-test-selection.json). The existing iPhone
and iPad test plans still control which devices run standard methods. Update the
list when you rename or remove a standard method. The build fails if a method in
`standard` is missing from the compiled inventory.

The [migration nightly](workflows/ios_ui_tests_nightly.yml) follows the iOS
end-to-end schedule at 04:00 UTC every day. It uses the unrestricted
`UI Tests` plan and runs on iPhone in production and internal modes.
If Xcode finds only standard methods, the workflow finishes after discovery.

The workflow retains its shared launch setup check for classes that inherit
directly from `XCTestCase`. This workflow does not change any Maestro flows.
