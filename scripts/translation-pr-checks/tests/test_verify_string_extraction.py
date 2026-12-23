#!/usr/bin/env python3

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT_PATH = Path(__file__).parents[1] / 'verify_string_extraction.py'
SOURCE = 'iOS/DuckDuckGo/UserText.swift'
CATALOG = 'iOS/DuckDuckGo/Localizable.xcstrings'
WIDGET_CATALOG = 'iOS/Widgets/Localizable.xcstrings'
SYNC_CATALOG = 'iOS/LocalPackages/SyncUI-iOS/Sources/SyncUI-iOS/Resources/Localizable.xcstrings'

WIDGET_SOURCE = 'iOS/Widgets/Support/UserTextShared.swift'
TUNNEL_SOURCE = 'iOS/PacketTunnelProvider/UserText.swift'
TUNNEL_CATALOG = 'iOS/PacketTunnelProvider/Localizable.xcstrings'
SYNC_SOURCE = 'iOS/LocalPackages/SyncUI-iOS/Sources/SyncUI-iOS/UserText.swift'
SYNC_PACKAGE = 'iOS/LocalPackages/SyncUI-iOS/Package.swift'
SYNC_MANIFEST = 'let package = Package(name: "SyncUI-iOS", products: [.library(name: "SyncUI-iOS", targets: ["SyncUI-iOS"])])\n'
AI_CHAT_SOURCE = 'SharedPackages/AIChat/Sources/AIChat/UserText.swift'
AI_CHAT_CATALOG = 'SharedPackages/AIChat/Sources/AIChat/Resources/Localizable.xcstrings'
AI_CHAT_PACKAGE = 'SharedPackages/AIChat/Package.swift'
AI_CHAT_MANIFEST = 'let package = Package(name: "AIChat", products: [.library(name: "AIChat", targets: ["AIChat"])])\n'
PROJECT = 'iOS/DuckDuckGo-iOS.xcodeproj/project.pbxproj'
APP, WIDGETS, TUNNEL = 'A' * 24, 'B' * 24, 'C' * 24


def project(app_products=()):
    def folder(object_id, path, exceptions=()):
        listed = ''.join(f'{exception} /* Exceptions */, ' for exception in exceptions)
        return (f'\t\t{object_id} /* {path} */ = {{isa = PBXFileSystemSynchronizedRootGroup; '
                f'exceptions = ({listed}); path = {path}; sourceTree = "<group>"; }};\n')

    def target(object_id, name, group, products=()):
        linked = ''.join(f'\t\t\t\t{index + 1:024X} /* {product} */,\n' for index, product in enumerate(products))
        return (f'\t\t{object_id} /* {name} */ = {{\n\t\t\tisa = PBXNativeTarget;\n'
                f'\t\t\tfileSystemSynchronizedGroups = (\n\t\t\t\t{group} /* {name} */,\n\t\t\t);\n'
                f'\t\t\tname = {name};\n\t\t\tpackageProductDependencies = (\n{linked}\t\t\t);\n'
                f'\t\t\tproductType = "com.apple.product-type.application";\n\t\t}};\n')

    def product(index, name):
        return (f'\t\t{index + 1:024X} /* {name} */ = {{\n\t\t\tisa = XCSwiftPackageProductDependency;\n'
                f'\t\t\tproductName = "{name}";\n\t\t}};\n')
    return ('// !$*UTF8*$!\n{\n\tobjects = {\n'
            + '\t\t' + 'E' * 24 + ' /* PBXFileSystemSynchronizedBuildFileExceptionSet */ = {\n'
            + '\t\t\tisa = PBXFileSystemSynchronizedBuildFileExceptionSet;\n'
            + '\t\t\tmembershipExceptions = (\n\t\t\t\tSupport/UserTextShared.swift,\n\t\t\t);\n'
            + f'\t\t\ttarget = {APP} /* DuckDuckGo */;\n\t\t}};\n'
            + folder('1' * 24, 'DuckDuckGo') + folder('2' * 24, 'Widgets', ['E' * 24])
            + folder('3' * 24, 'PacketTunnelProvider')
            + ''.join(product(index, name) for index, name in enumerate(app_products))
            + target(APP, 'DuckDuckGo', '1' * 24, app_products) + target(WIDGETS, 'Widgets', '2' * 24)
            + target(TUNNEL, 'PacketTunnelProvider', '3' * 24)
            + '\t};\n}\n')



def swift(*calls):
    return ''.join(f'let s{index} = {call}\n' for index, call in enumerate(calls))


def localized(key, value=None, bundle=None, comment='A comment (with parentheses)'):
    bundle_argument = f', bundle: {bundle}' if bundle else ''
    value_argument = f', value: "{value}"' if value is not None else ''
    return f'NSLocalizedString("{key}"{bundle_argument}{value_argument}, comment: "{comment}")'


def catalog(values, state='new', **entry):
    return json.dumps({'sourceLanguage': 'en', 'version': '1.0', 'strings': {
        key: {**entry, 'localizations': {'en': {'stringUnit': {'state': state, 'value': value}}}}
        for key, value in values.items()}})


def plural_catalog(values, key, english, specifier):
    data = json.loads(catalog(values))
    data['strings'][key] = {'localizations': {'en': {
        'stringUnit': {'state': 'translated', 'value': english},
        'substitutions': {'popups': {'argNum': 1, 'formatSpecifier': specifier, 'variations': {'plural': {
            'one': {'stringUnit': {'state': 'translated', 'value': '%arg pop-up'}},
            'other': {'stringUnit': {'state': 'translated', 'value': '%arg pop-ups'}}}}}}}}}
    return json.dumps(data)


class VerifyStringExtractionTests(unittest.TestCase):

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.repo = Path(directory.name)
        self.git('init', '-q')
        self.git('config', 'user.name', 'Test')
        self.git('config', 'user.email', 'test@example.com')

    def git(self, *args):
        subprocess.run(['git', *args], cwd=self.repo, check=True, capture_output=True)

    def write(self, path, content):
        file = self.repo / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(content, encoding='utf-8')

    def commit_base(self, files):
        for path, content in files.items():
            self.write(path, content)
        self.git('add', '.')
        self.git('commit', '-q', '-m', 'Base')
        self.git('update-ref', 'refs/remotes/origin/main', 'HEAD')

    def check(self, platform='iOS'):
        environment = {key: value for key, value in os.environ.items() if key != 'GITHUB_BASE_REF'}
        return subprocess.run([sys.executable, str(SCRIPT_PATH), '--platform', platform],
                              cwd=self.repo, capture_output=True, text=True, check=False, env=environment)

    def testWhenTheCodeChangesEnglishThatTheCatalogKeepsThenTheCheckFails(self):
        self.commit_base({SOURCE: swift(localized('a', 'Old A'), localized('b', 'Old B')),
                          CATALOG: catalog({'a': 'Old A', 'b': 'Old B'})})
        self.write(SOURCE, swift(localized('a', 'New A'), localized('b', 'New B')))
        self.write(CATALOG, catalog({'a': 'New A', 'b': 'Old B'}))

        result = self.check()

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('Key: b', result.stdout)
        self.assertNotIn('Key: a', result.stdout)

    def testWhenTheCatalogHasTheCodesEnglishThenTheCheckPasses(self):
        self.commit_base({SOURCE: swift(localized('a', 'Old')), CATALOG: catalog({'a': 'Old'})})
        self.write(SOURCE, swift(localized('a', 'Tap \\"%@\\" to see %lld tabs')))
        self.write(CATALOG, catalog({'a': 'Tap "%1$@" to see %2$lld tabs'}))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenANewKeysCatalogEnglishIsNotLeftToXcodeThenTheCheckFails(self):
        self.commit_base({PROJECT: project(), SOURCE: swift(), CATALOG: catalog({})})
        self.write(SOURCE, swift(localized('title', 'Settings')))
        for state in ('translated', 'needs_review'):
            with self.subTest(state=state):
                self.write(CATALOG, catalog({'title': 'Settings'}, state=state))

                result = self.check()

                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("Strings whose English Xcode can't update from the code", result.stdout)
                self.assertIn('Key: title', result.stdout)

    def testWhenEnglishMarkedTranslatedIsEditedByHandToMatchTheCodeThenTheCheckFails(self):
        self.commit_base({PROJECT: project(), SOURCE: swift(localized('title', 'Settings')),
                          CATALOG: catalog({'title': 'Settings'}, state='translated')})
        self.write(SOURCE, swift(localized('title', 'Preferences')))
        self.write(CATALOG, catalog({'title': 'Preferences'}, state='translated'))

        result = self.check()

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("Strings whose English Xcode can't update from the code", result.stdout)

    def testWhenAStringReadFromTheAIChatBundleHasItsEnglishMarkedTranslatedThenTheCheckFails(self):
        for bundle in ('.aiChat', 'Bundle.aiChat'):
            with self.subTest(bundle=bundle):
                self.commit_base({PROJECT: project(), AI_CHAT_PACKAGE: AI_CHAT_MANIFEST,
                                  AI_CHAT_SOURCE: swift(localized('skill', 'Explain', bundle=bundle)),
                                  AI_CHAT_CATALOG: catalog({'skill': 'Explain'}, state='translated')})
                self.write(AI_CHAT_SOURCE, swift(localized('skill', 'Explain This', bundle=bundle)))
                self.write(AI_CHAT_CATALOG, catalog({'skill': 'Explain This'}, state='translated'))

                result = self.check()

                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("Strings whose English Xcode can't update from the code", result.stdout)

    def testWhenAManualEntrysEnglishIsMarkedTranslatedThenTheCheckPasses(self):
        self.commit_base({PROJECT: project(), SOURCE: swift(), CATALOG: catalog({})})
        self.write(SOURCE, swift(localized('title', 'Settings')))
        self.write(CATALOG, catalog({'title': 'Settings'}, state='translated', extractionState='manual'))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenAnotherTargetsCatalogMarksTheSameKeysEnglishTranslatedThenTheCheckPasses(self):
        self.commit_base({PROJECT: project(), SOURCE: swift(), CATALOG: catalog({}),
                          WIDGET_CATALOG: catalog({'title': 'Widget'}, state='translated')})
        self.write(SOURCE, swift(localized('title', 'Settings')))
        self.write(CATALOG, catalog({'title': 'Settings'}))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenANewKeyIsInTheCatalogWithOtherEnglishThenTheCheckFails(self):
        self.commit_base({SOURCE: swift(localized('a', 'A')), CATALOG: catalog({'a': 'A'})})
        self.write(SOURCE, swift(localized('a', 'A'), localized('b', 'New B')))
        self.write(CATALOG, catalog({'a': 'A', 'b': 'Draft B'}))

        result = self.check()

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('Key: b', result.stdout)

    def testWhenANewKeyHasNoEnglishInCodeThenTheNextCallsEnglishIsNotComparedWithIt(self):
        self.commit_base({SOURCE: swift(localized('a', 'A')), CATALOG: catalog({'a': 'A'})})
        self.write(SOURCE, swift(localized('count'), localized('a', 'New A')))
        self.write(CATALOG, catalog({'a': 'New A', 'count': '%lld items'}))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenAMultilineValueMatchesTheCatalogThenTheCheckPasses(self):
        self.commit_base({SOURCE: swift(localized('a', 'A')), CATALOG: catalog({'a': 'A'})})
        self.write(SOURCE, 'let s = NSLocalizedString("b", value: """\n'
                           '        Ready to "browse"?\n'
                           '\n'
                           '        Visit duckduckgo.com \\\n'
                           '        today.\n'
                           '        """, comment: "Share sheet")\n')
        self.write(CATALOG, catalog({'a': 'A', 'b': 'Ready to "browse"?\n\nVisit duckduckgo.com today.'}))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenAMultilineValueChangesButTheCatalogDoesNotThenTheCheckFails(self):
        self.commit_base({SOURCE: swift(localized('a', 'A')), CATALOG: catalog({'a': 'A'})})
        self.write(SOURCE, 'let s = NSLocalizedString("b", value: """\n    New text\n    """, comment: "c")\n')
        self.write(CATALOG, catalog({'a': 'A', 'b': 'Old text'}))

        result = self.check()

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('Key: b', result.stdout)

    def testWhenAPluralCatalogEntryReadsTheCodesArgumentsThenTheCheckPasses(self):
        self.commit_base({PROJECT: project(), SOURCE: swift(localized('a', 'A')), CATALOG: catalog({'a': 'A'})})
        self.write(SOURCE, swift(localized('a', 'A'), localized('popups', 'Blocked %d pop-ups')))
        self.write(CATALOG, plural_catalog({'a': 'A'}, 'popups', 'Blocked %#@popups@', 'd'))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenAPluralCatalogEntryReadsOtherArgumentsThenTheCheckFails(self):
        self.commit_base({SOURCE: swift(localized('a', 'A')), CATALOG: catalog({'a': 'A'})})
        self.write(SOURCE, swift(localized('a', 'A'), localized('popups', 'Blocked pop-ups on %@')))
        self.write(CATALOG, plural_catalog({'a': 'A'}, 'popups', 'Blocked %#@popups@', 'd'))

        result = self.check()

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('Key: popups', result.stdout)

    def testWhenASharedSourceChangesEnglishThatOnlyOneTargetsCatalogTakesThenTheCheckFails(self):
        self.commit_base({SOURCE: swift(localized('vpn', 'Old')), CATALOG: catalog({'vpn': 'Old'}),
                          WIDGET_CATALOG: catalog({'vpn': 'Old'})})
        self.write(SOURCE, swift(localized('vpn', 'New')))
        self.write(CATALOG, catalog({'vpn': 'New'}))

        result = self.check()

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('Key: vpn', result.stdout)

    def testWhenASharedSourceChangesEnglishThatEveryTargetsCatalogTakesThenTheCheckPasses(self):
        self.commit_base({SOURCE: swift(localized('vpn', 'Old')), CATALOG: catalog({'vpn': 'Old'}),
                          WIDGET_CATALOG: catalog({'vpn': 'Old'})})
        self.write(SOURCE, swift(localized('vpn', 'New')))
        self.write(CATALOG, catalog({'vpn': 'New'}))
        self.write(WIDGET_CATALOG, catalog({'vpn': 'New'}))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenAnotherTargetHasTheKeyWithItsOwnEnglishThenOnlyThisCodesCatalogMustMatch(self):
        self.commit_base({SOURCE: swift(localized('limit', 'Manage')), CATALOG: catalog({'limit': 'Manage'}),
                          SYNC_CATALOG: catalog({'limit': 'Manage passwords…'})})
        self.write(SOURCE, swift(localized('limit', 'Manage Passwords')))
        self.write(CATALOG, catalog({'limit': 'Manage Passwords'}))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenASharedProjectSourceChangesEnglishThatOnlyOneTargetsCatalogTakesThenTheCheckFails(self):
        self.commit_base({PROJECT: project(), WIDGET_SOURCE: swift(localized('vpn', 'Old')),
                          CATALOG: catalog({'vpn': 'Old'}), WIDGET_CATALOG: catalog({'vpn': 'Old'})})
        self.write(WIDGET_SOURCE, swift(localized('vpn', 'New')))
        self.write(WIDGET_CATALOG, catalog({'vpn': 'New'}))

        result = self.check()

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('Key: vpn', result.stdout)

    def testWhenAPackageDeclaresTheSameKeyAndEnglishThenOnlyTheAppsCatalogMustChange(self):
        self.commit_base({PROJECT: project(), 'iOS/LocalPackages/SyncUI-iOS/Package.swift': '',
                          SOURCE: swift(localized('sync.disabled', 'Sync is off')),
                          SYNC_SOURCE: swift(localized('sync.disabled', 'Sync is off')),
                          CATALOG: catalog({'sync.disabled': 'Sync is off'}),
                          SYNC_CATALOG: catalog({'sync.disabled': 'Sync is off'})})
        self.write(SOURCE, swift(localized('sync.disabled', 'Sync is paused')))
        self.write(CATALOG, catalog({'sync.disabled': 'Sync is paused'}))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenAnotherTargetDeclaresTheSameKeyAndEnglishThenOnlyThisTargetsCatalogMustChange(self):
        self.commit_base({PROJECT: project(), SOURCE: swift(localized('vpn.title', 'VPN')),
                          TUNNEL_SOURCE: swift(localized('vpn.title', 'VPN')),
                          CATALOG: catalog({'vpn.title': 'VPN'}), TUNNEL_CATALOG: catalog({'vpn.title': 'VPN'})})
        self.write(SOURCE, swift(localized('vpn.title', 'DuckDuckGo VPN')))
        self.write(CATALOG, catalog({'vpn.title': 'DuckDuckGo VPN'}))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenASharedProjectSourceAddsAStringThatOnlyOneTargetsCatalogHasThenTheCheckFails(self):
        self.commit_base({PROJECT: project(), WIDGET_SOURCE: swift(localized('vpn', 'VPN')),
                          CATALOG: catalog({'vpn': 'VPN'}), WIDGET_CATALOG: catalog({'vpn': 'VPN'})})
        self.write(WIDGET_SOURCE, swift(localized('vpn', 'VPN'), localized('vpn.on', 'On')))
        self.write(CATALOG, catalog({'vpn': 'VPN', 'vpn.on': 'On'}))

        result = self.check()

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('New strings missing from string files', result.stdout)
        self.assertIn('Key: vpn.on', result.stdout)

    def testWhenASharedProjectSourceAddsAStringThatEveryTargetsCatalogHasThenTheCheckPasses(self):
        self.commit_base({PROJECT: project(), WIDGET_SOURCE: swift(localized('vpn', 'VPN')),
                          CATALOG: catalog({'vpn': 'VPN'}), WIDGET_CATALOG: catalog({'vpn': 'VPN'})})
        self.write(WIDGET_SOURCE, swift(localized('vpn', 'VPN'), localized('vpn.on', 'On')))
        self.write(CATALOG, catalog({'vpn': 'VPN', 'vpn.on': 'On'}))
        self.write(WIDGET_CATALOG, catalog({'vpn': 'VPN', 'vpn.on': 'On'}))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenAPackageStringReadFromTheMainBundleChangesOnlyInThePackageCatalogThenTheCheckFails(self):
        self.commit_base({PROJECT: project(), 'iOS/LocalPackages/SyncUI-iOS/Package.swift': '',
                          SYNC_SOURCE: swift(localized('sync.limit', 'Manage')),
                          CATALOG: catalog({'sync.limit': 'Manage'}), SYNC_CATALOG: catalog({'sync.limit': 'Manage'})})
        self.write(SYNC_SOURCE, swift(localized('sync.limit', 'Manage Bookmarks')))
        self.write(SYNC_CATALOG, catalog({'sync.limit': 'Manage Bookmarks'}))

        result = self.check()

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('Key: sync.limit', result.stdout)

    def testWhenAPackageAddsAStringReadFromTheMainBundleThenTheCheckWarnsWithoutFailing(self):
        self.commit_base({PROJECT: project(app_products=['SyncUI-iOS']), SYNC_PACKAGE: SYNC_MANIFEST,
                          SYNC_SOURCE: swift(localized('sync.title', 'Sync')),
                          CATALOG: catalog({'sync.title': 'Sync'}), SYNC_CATALOG: catalog({})})
        self.write(SYNC_SOURCE, swift(localized('sync.title', 'Sync'), localized('sync.limit', 'Manage')))
        self.write(SYNC_CATALOG, catalog({'sync.limit': 'Manage'}))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("Package strings read from the app's bundle", result.stdout)
        self.assertIn('Key: sync.limit', result.stdout)

    def testWhenAStringReadFromAnotherBundleHasOnlyAStaleCatalogEntryThenTheCheckFails(self):
        stale = json.loads(catalog({'sync.limit': 'Manage'}))
        stale['strings']['sync.limit']['extractionState'] = 'stale'
        self.commit_base({PROJECT: project(), SYNC_PACKAGE: SYNC_MANIFEST, SYNC_SOURCE: swift(),
                          SYNC_CATALOG: json.dumps(stale)})
        self.write(SYNC_SOURCE, swift(localized('sync.limit', 'Manage', bundle='Bundle.sync')))

        result = self.check()

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('Key: sync.limit', result.stdout)

    def testWhenAPackageStringReadFromItsModuleChangesInThePackageCatalogThenTheCheckPasses(self):
        self.commit_base({PROJECT: project(), 'iOS/LocalPackages/SyncUI-iOS/Package.swift': '',
                          SYNC_SOURCE: swift(localized('sync.limit', 'Manage', bundle='Bundle.module')),
                          CATALOG: catalog({'sync.limit': 'Manage'}), SYNC_CATALOG: catalog({'sync.limit': 'Manage'})})
        self.write(SYNC_SOURCE, swift(localized('sync.limit', 'Manage Bookmarks', bundle='Bundle.module')))
        self.write(SYNC_CATALOG, catalog({'sync.limit': 'Manage Bookmarks'}))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenAPackageStringReadFromTheMainBundleChangesInItsHostAppsCatalogThenTheCheckPasses(self):
        self.commit_base({PROJECT: project(app_products=['SyncUI-iOS']), SYNC_PACKAGE: SYNC_MANIFEST,
                          SYNC_SOURCE: swift(localized('sync.limit', 'Manage passwords')),
                          CATALOG: catalog({'sync.limit': 'Manage passwords'}),
                          SYNC_CATALOG: catalog({'sync.limit': 'Manage passwords'})})
        self.write(SYNC_SOURCE, swift(localized('sync.limit', 'Manage your passwords')))
        self.write(CATALOG, catalog({'sync.limit': 'Manage your passwords'}))
        self.write(SYNC_CATALOG, catalog({'sync.limit': 'Manage your passwords'}))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenCodeChangesTheEnglishOfAKeyOnlyCatalogEntryThenTheCheckFails(self):
        key_only = json.dumps({'sourceLanguage': 'en', 'version': '1.0', 'strings': {'today': {}}})
        self.commit_base({SOURCE: swift(localized('today', 'today')), CATALOG: key_only})
        self.write(SOURCE, swift(localized('today', 'This morning')))
        self.write(CATALOG, key_only + ' ')

        result = self.check()

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('Key: today', result.stdout)

    def testWhenThePluralWordingChangesInCodeButNotInTheCatalogThenTheCheckFails(self):
        self.commit_base({SOURCE: swift(localized('popups', 'Blocked %d pop-ups')),
                          CATALOG: plural_catalog({}, 'popups', 'Blocked %#@popups@', 'd')})
        self.write(SOURCE, swift(localized('popups', 'Allowed %d pop-ups')))
        self.write(CATALOG, plural_catalog({}, 'popups', 'Blocked %#@popups@', 'd') + ' ')

        result = self.check()

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('Key: popups', result.stdout)

    def testWhenThePluralWordingChangesInCodeAndCatalogThenTheCheckPasses(self):
        self.commit_base({SOURCE: swift(localized('popups', 'Blocked %d pop-ups')),
                          CATALOG: plural_catalog({}, 'popups', 'Blocked %#@popups@', 'd')})
        self.write(SOURCE, swift(localized('popups', 'Allowed %d pop-ups')))
        self.write(CATALOG, plural_catalog({}, 'popups', 'Allowed %#@popups@', 'd'))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenOnlyAMultilineTranslatorCommentChangesAndTheCatalogKeepsTheOldOneThenTheCheckFails(self):
        def call(comment):
            return f'let s0 = NSLocalizedString("tabs", value: "Tabs", comment: """\n    {comment}\n    """)\n'
        self.commit_base({SOURCE: call('Tab switcher title'), CATALOG: catalog({'tabs': 'Tabs'}, comment='Tab switcher title')})
        self.write(SOURCE, call('Title of the tab switcher, a noun'))

        result = self.check()

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('Key: tabs', result.stdout)

    def testWhenAPackageStringReadFromBundleMacroChangesInThePackageCatalogThenTheCheckPasses(self):
        self.commit_base({PROJECT: project(app_products=['SyncUI-iOS']), SYNC_PACKAGE: SYNC_MANIFEST,
                          SYNC_SOURCE: swift(localized('sync.limit', 'Manage', bundle='#bundle')),
                          CATALOG: catalog({}), SYNC_CATALOG: catalog({'sync.limit': 'Manage'})})
        self.write(SYNC_SOURCE, swift(localized('sync.limit', 'Manage Bookmarks', bundle='#bundle')))
        self.write(SYNC_CATALOG, catalog({'sync.limit': 'Manage Bookmarks'}))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenATranslatorCommentIsRemovedFromTheCallAndTheCatalogThenTheCheckPasses(self):
        self.commit_base({SOURCE: swift(localized('tabs', 'Tabs', comment='Tab switcher title')),
                          CATALOG: json.dumps({'sourceLanguage': 'en', 'version': '1.0', 'strings': {'tabs': {
                              'comment': 'Tab switcher title', 'localizations': json.loads(catalog({'tabs': 'Tabs'}))[
                                  'strings']['tabs']['localizations']}}})})
        self.write(SOURCE, swift(localized('tabs', 'Tabs', comment='')))
        self.write(CATALOG, catalog({'tabs': 'Tabs'}))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testBaseContentsAreReadForEveryPathIncludingMissingOnesAndOnesWithSpaces(self):
        self.commit_base({'a b.strings': '"a" = "A";\n', 'c.strings': 'C\n'})
        script = ('import json, sys; sys.path.insert(0, sys.argv[1]); import localization_utils; '
                  'print(json.dumps(localization_utils.get_files_content_at_base(["a b.strings", "gone.strings", "c.strings"])))')
        environment = {key: value for key, value in os.environ.items() if key != 'GITHUB_BASE_REF'}

        result = subprocess.run([sys.executable, '-c', script, str(SCRIPT_PATH.parent)], cwd=self.repo,
                                capture_output=True, text=True, check=True, env=environment)

        self.assertEqual(json.loads(result.stdout), {'a b.strings': '"a" = "A";\n', 'gone.strings': '', 'c.strings': 'C\n'})

    def testWhenOnlyATranslatorCommentChangesAndTheCatalogKeepsTheOldOneThenTheCheckFails(self):
        def commented(comment):
            data = json.loads(catalog({'tabs': 'Tabs'}))
            data['strings']['tabs']['comment'] = comment
            return json.dumps(data)
        self.commit_base({SOURCE: swift(localized('tabs', 'Tabs', comment='Tab switcher title')),
                          CATALOG: commented('Tab switcher title')})
        self.write(SOURCE, swift(localized('tabs', 'Tabs', comment='Title of the tab switcher, a noun')))

        failing = self.check()
        self.write(CATALOG, commented('Title of the tab switcher, a noun'))
        passing = self.check()

        self.assertEqual(failing.returncode, 1, failing.stdout)
        self.assertIn('Key: tabs', failing.stdout)
        self.assertEqual(passing.returncode, 0, passing.stdout)

    def testWhenAValueIsAddedToACallWithoutTheCatalogFollowingThenTheCheckFails(self):
        self.commit_base({SOURCE: swift(localized('popups')),
                          CATALOG: plural_catalog({}, 'popups', 'Blocked %#@popups@', 'd')})
        self.write(SOURCE, swift(localized('popups', 'Allowed %d pop-ups')))

        result = self.check()

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('Key: popups', result.stdout)

    def testWhenAValueIsAddedToACallAndTheCatalogFollowsThenTheCheckPasses(self):
        self.commit_base({SOURCE: swift(localized('popups')),
                          CATALOG: plural_catalog({}, 'popups', 'Blocked %#@popups@', 'd')})
        self.write(SOURCE, swift(localized('popups', 'Allowed %d pop-ups')))
        self.write(CATALOG, plural_catalog({}, 'popups', 'Allowed %#@popups@', 'd'))

        result = self.check()

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenATargetWithoutACatalogGainsAStringThatAnotherTargetsCatalogHasThenTheCheckFails(self):
        self.commit_base({PROJECT: project(), TUNNEL_SOURCE: swift(localized('a', 'A')), CATALOG: catalog({'done': 'Done'})})
        self.write(TUNNEL_SOURCE, swift(localized('a', 'A'), localized('done', 'Done')))

        result = self.check()

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('New strings missing from string files', result.stdout)
        self.assertIn('Key: done', result.stdout)


if __name__ == '__main__':
    unittest.main()
