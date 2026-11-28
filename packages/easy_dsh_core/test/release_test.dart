// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:test/test.dart';

const String _nodeIndex = '''
[
  {
    "version": "v26.13.1",
    "date": "2026-10-28",
    "files": ["headers", "linux-arm64", "linux-armv7l", "linux-x64",
              "osx-arm64-tar", "osx-x64-tar", "src",
              "win-arm64-zip", "win-x64-zip"],
    "lts": false
  },
  {
    "version": "v24.9.0",
    "date": "2026-09-01",
    "files": ["headers", "linux-arm64", "linux-armv7l", "linux-x64",
              "osx-arm64-tar", "osx-x64-tar", "src",
              "win-arm64-zip", "win-x64-zip"],
    "lts": "Krypton"
  },
  {
    "version": "v22.20.0",
    "date": "2026-06-01",
    "files": ["headers", "linux-arm64", "linux-x64", "src"],
    "lts": "Jod"
  }
]
''';

const String _nodeIndexX64Only = '''
[
  {"version": "v26.13.1", "files": ["linux-x64"], "lts": false},
  {"version": "v24.9.0", "files": ["linux-x64"], "lts": "Krypton"}
]
''';

const String _registry = '''
{
  "name": "@deepseek-ai/dsh",
  "dist-tags": {
    "latest": "0.2.2",
    "next": "0.2.2-rc.5",
    "beta": "0.3.0-beta.1"
  },
  "versions": {
    "0.2.2": {"engines": {"node": ">=24.9.0"}},
    "0.2.2-rc.5": {"engines": {"node": ">=24.8.0"}},
    "0.1.0": {"engines": {"node": "^22.0.0"}},
    "0.3.0-beta.1": {"engines": {"node": ">=22.14.0"}},
    "0.4.0": {}
  }
}
''';

/// Versions in strict ascending order; adjacent pairs must compare below.
const List<String> _ascending = <String>[
  '0.0.0-alpha',
  '0.0.0-alpha.1',
  '0.2.2-rc.5',
  '0.2.2-rc.10',
  '0.2.2',
  '1.9.0',
  '1.10.0',
  '24.22.3-r0',
  '24.22.3',
  '26.9.9',
  '26.13.1',
];

void main() {
  group('SemanticVersion', () {
    test('parses the versions the app compares', () {
      final node = SemanticVersion.parse('v26.13.1');
      expect(node.major, 26);
      expect(node.minor, 13);
      expect(node.patch, 1);
      expect(node.toString(), '26.13.1');

      final ubuntu = SemanticVersion.parse('24.22.3-r0');
      expect(ubuntu.prerelease, ['r0']);
      expect(ubuntu.isPrerelease, isTrue);
      expect(ubuntu.toString(), '24.22.3-r0');

      final dsh = SemanticVersion.parse('0.2.2-rc.5');
      expect(dsh.prerelease, ['rc', '5']);
      expect(dsh.toString(), '0.2.2-rc.5');
    });

    test('pads missing numeric parts', () {
      expect(SemanticVersion.parse('v24.9').toString(), '24.9.0');
      expect(SemanticVersion.parse('24').toString(), '24.0.0');
      expect(SemanticVersion.parse('v24.9'), SemanticVersion.parse('24.9.0'));
    });

    test('sorts prereleases below releases', () {
      expect(SemanticVersion.parse('24.22.3-r0').isPrerelease, isTrue);
      expect(
        SemanticVersion.parse('24.22.3-r0')
            .compareTo(SemanticVersion.parse('24.22.3')),
        lessThan(0),
      );
    });

    test('orders the table strictly', () {
      for (var index = 0; index < _ascending.length - 1; index++) {
        final lower = SemanticVersion.parse(_ascending[index]);
        final higher = SemanticVersion.parse(_ascending[index + 1]);
        expect(lower.compareTo(higher), lessThan(0), reason: lower.toString());
        expect(lower.atLeast(higher), isFalse);
        expect(higher.atLeast(lower), isTrue);
      }
    });

    test('treats equal versions as at least each other', () {
      final version = SemanticVersion.parse('26.13.1');
      expect(version.atLeast(version), isTrue);
      expect(version.compareTo(version), 0);
    });

    test('compares prerelease segments numerically when both are numbers', () {
      expect(
        SemanticVersion.parse('0.2.2-rc.5')
            .compareTo(SemanticVersion.parse('0.2.2-rc.10')),
        lessThan(0),
      );
      expect(
        SemanticVersion.parse('0.2.2-alpha')
            .compareTo(SemanticVersion.parse('0.2.2-alpha-1')),
        lessThan(0),
      );
    });

    test('rejects strings that are not simple versions', () {
      for (final input in <String>[
        '',
        'v',
        'abc',
        '1.2.3.4',
        '1.2.3-',
        '1.2.3-rc..1',
        '1.2.3+build.5',
        '>=24.9.0',
        '  ',
      ]) {
        expect(SemanticVersion.tryParse(input), isNull, reason: input);
        expect(() => SemanticVersion.parse(input), throwsFormatException);
      }
    });

    test('has value equality', () {
      expect(SemanticVersion.parse('v24.9.0'), SemanticVersion.parse('24.9.0'));
      expect(
        SemanticVersion.parse('v24.9.0').hashCode,
        SemanticVersion.parse('24.9.0').hashCode,
      );
      expect(
        SemanticVersion.parse('v24.9.0'),
        isNot(SemanticVersion.parse('24.9.1')),
      );
    });
  });

  group('pickLatestLtsNode', () {
    test('picks the newest LTS line, not the newest release', () {
      final release = pickLatestLtsNode(
        _nodeIndex,
        platform: 'linux',
        arch: 'arm64',
      );
      expect(release, isNotNull);
      expect(release!.version, 'v24.9.0');
      expect(release.lts, 'Krypton');
      expect(release.platform, 'linux');
      expect(release.arch, 'arm64');
      expect(release.zip, isFalse);
      expect(
        release.download,
        Uri.parse(
          'https://nodejs.org/dist/v24.9.0/node-v24.9.0-linux-arm64.tar.gz',
        ),
      );
      expect(
        release.checksums,
        Uri.parse('https://nodejs.org/dist/v24.9.0/SHASUMS256.txt'),
      );
    });

    test('uses the darwin file names for macOS', () {
      final release = pickLatestLtsNode(
        _nodeIndex,
        platform: 'darwin',
        arch: 'arm64',
      );
      expect(
        release?.download,
        Uri.parse(
          'https://nodejs.org/dist/v24.9.0/node-v24.9.0-darwin-arm64.tar.gz',
        ),
      );
    });

    test('uses the zip for Windows', () {
      final release = pickLatestLtsNode(
        _nodeIndex,
        platform: 'win',
        arch: 'x64',
      );
      expect(release?.zip, isTrue);
      expect(
        release?.download,
        Uri.parse('https://nodejs.org/dist/v24.9.0/node-v24.9.0-win-x64.zip'),
      );
    });

    test('returns null when the index has no LTS line', () {
      final release = pickLatestLtsNode(
        '[{"version": "v26.13.1", "files": ["linux-x64"], "lts": false}]',
        platform: 'linux',
        arch: 'x64',
      );
      expect(release, isNull);
    });

    test('skips an LTS entry that lacks the platform file', () {
      expect(
        pickLatestLtsNode(_nodeIndexX64Only, platform: 'linux', arch: 'arm64'),
        isNull,
      );
    });

    test('tolerates an index without file lists', () {
      final release = pickLatestLtsNode(
        '[{"version": "v24.9.0", "lts": "Krypton"}]',
        platform: 'linux',
        arch: 'x64',
      );
      expect(release?.version, 'v24.9.0');
    });

    test('returns null for unusable input', () {
      expect(
        pickLatestLtsNode('not json', platform: 'linux', arch: 'x64'),
        isNull,
      );
      expect(
        pickLatestLtsNode(_nodeIndex, platform: 'freebsd', arch: 'x64'),
        isNull,
      );
      expect(
        pickLatestLtsNode(_nodeIndex, platform: 'win', arch: 'armv7l'),
        isNull,
      );
    });
  });

  group('pickLatestNode', () {
    test('picks the newest release regardless of LTS', () {
      final release = pickLatestNode(
        _nodeIndex,
        platform: 'linux',
        arch: 'x64',
      );
      expect(release?.version, 'v26.13.1');
      expect(release?.lts, isEmpty);
      expect(
        release?.download,
        Uri.parse(
          'https://nodejs.org/dist/v26.13.1/node-v26.13.1-linux-x64.tar.gz',
        ),
      );
    });

    test('returns null for an unusable index', () {
      expect(pickLatestNode('[]', platform: 'linux', arch: 'x64'), isNull);
    });
  });

  group('nodeVersionIsUsable', () {
    test('compares against the default minimum', () {
      expect(nodeVersionIsUsable('v26.13.1'), isTrue);
      expect(nodeVersionIsUsable('24.9.0'), isTrue);
      expect(nodeVersionIsUsable('v24.8.9'), isFalse);
      expect(nodeVersionIsUsable('23.11.0'), isFalse);
      expect(nodeVersionIsUsable('dev'), isFalse);
    });

    test('honours a custom minimum', () {
      expect(nodeVersionIsUsable('23.11.0', minimum: '22.0.0'), isTrue);
      expect(nodeVersionIsUsable('v24.9.0', minimum: '24.10.0'), isFalse);
    });
  });

  group('parseDshRegistry', () {
    test('reads the latest tag and every dist-tag', () {
      final release = parseDshRegistry(_registry);
      expect(release.latest, '0.2.2');
      expect(release.distTags['next'], '0.2.2-rc.5');
      expect(release.distTags['beta'], '0.3.0-beta.1');
      expect(release.distTags.length, 3);
    });

    test('rejects a document without a latest tag', () {
      expect(
        () => parseDshRegistry('{"dist-tags": {}}'),
        throwsFormatException,
      );
      expect(
        () => parseDshRegistry('{"dist-tags": {"latest": " "}}'),
        throwsFormatException,
      );
    });

    test('rejects unreadable documents', () {
      expect(() => parseDshRegistry('not json'), throwsFormatException);
      expect(() => parseDshRegistry('[]'), throwsFormatException);
    });
  });

  group('checkDshUpdate', () {
    test('offers an install when nothing is installed', () {
      final update = checkDshUpdate(installed: null, latest: '0.2.2');
      expect(update.installed, isNull);
      expect(update.latest, '0.2.2');
      expect(update.available, isTrue);
    });

    test('does not offer an update for the current version', () {
      expect(
        checkDshUpdate(installed: '0.2.2', latest: '0.2.2').available,
        isFalse,
      );
      expect(
        checkDshUpdate(installed: 'v0.2.2', latest: '0.2.2').available,
        isFalse,
      );
    });

    test('offers an update for an older version', () {
      expect(
        checkDshUpdate(installed: '0.1.0', latest: '0.2.2').available,
        isTrue,
      );
      expect(
        checkDshUpdate(installed: '0.2.2-rc.5', latest: '0.2.2').available,
        isTrue,
      );
    });

    test('does not offer a downgrade', () {
      expect(
        checkDshUpdate(installed: '0.3.0', latest: '0.2.2').available,
        isFalse,
      );
    });

    test('offers an update when the installed version is unreadable', () {
      expect(
        checkDshUpdate(installed: 'development', latest: '0.2.2').available,
        isTrue,
      );
    });

    test('never offers an update without a latest version', () {
      expect(checkDshUpdate(installed: null, latest: '').available, isFalse);
      expect(
        checkDshUpdate(installed: '0.1.0', latest: ' ').available,
        isFalse,
      );
    });
  });

  group('minimumNodeFromRegistry', () {
    test('reads engines.node from the latest manifest', () {
      expect(minimumNodeFromRegistry(_registry), '24.9.0');
    });

    test('reads the manifest of a chosen version', () {
      expect(
        minimumNodeFromRegistry(_registry, version: '0.2.2-rc.5'),
        '24.8.0',
      );
      expect(minimumNodeFromRegistry(_registry, version: '0.1.0'), '22.0.0');
    });

    test('returns null when the version or engine is missing', () {
      expect(minimumNodeFromRegistry(_registry, version: '9.9.9'), isNull);
      expect(minimumNodeFromRegistry(_registry, version: '0.4.0'), isNull);
      expect(minimumNodeFromRegistry('not json'), isNull);
      expect(minimumNodeFromRegistry('{"versions": []}'), isNull);
    });
  });

  group('dshVersionAtLeast', () {
    test('compares versions rather than strings', () {
      expect(dshVersionAtLeast('0.2.2', '0.2.2'), isTrue);
      expect(dshVersionAtLeast('0.2.1', '0.2.2'), isFalse);
      expect(dshVersionAtLeast('0.3.0', '0.2.2'), isTrue);
      expect(dshVersionAtLeast('v0.2.2', '0.2.2'), isTrue);
      expect(dshVersionAtLeast('0.10.0', '0.9.0'), isTrue);
      expect(dshVersionAtLeast('dev', '0.2.2'), isFalse);
    });
  });
}
