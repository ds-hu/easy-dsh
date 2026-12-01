// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:easy_dsh/src/local/npm_tree.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// The npm tree diet is pure filesystem logic, so it is pinned here with a
/// small synthetic tree; the real npm invocation and the Android deploy are
/// exercised by the manual `android-local-e2e` workflow.
void main() {
  late Directory temporary;
  late Directory nodeModules;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('easy-dsh-npm-tree-');
    nodeModules = Directory(p.join(temporary.path, 'node_modules'));
  });

  tearDown(() async {
    if (await temporary.exists()) await temporary.delete(recursive: true);
  });

  File writePackage(
    String relative, {
    required String name,
    required String version,
  }) {
    final file = File(p.join(temporary.path, relative))
      ..createSync(recursive: true);
    file.writeAsStringSync(
      jsonEncode(<String, String>{'name': name, 'version': version}),
    );
    return file;
  }

  File writeFile(String relative, [String contents = '']) {
    final file = File(p.join(temporary.path, relative))
      ..createSync(recursive: true);
    file.writeAsStringSync(contents);
    return file;
  }

  void buildTree() {
    Directory(p.join(temporary.path, 'node_modules'))
        .createSync(recursive: true);
    writePackage(
      'node_modules/zod/package.json',
      name: 'zod',
      version: '4.6.6',
    );
    writePackage(
      'node_modules/@deepseek-ai/dsh/package.json',
      name: '@deepseek-ai/dsh',
      version: '0.2.2-rc.5',
    );
    for (final dependent in <String>['a', 'b']) {
      writePackage(
        'node_modules/@deepseek-ai/dsh/node_modules/$dependent/node_modules/'
        'zod/package.json',
        name: 'zod',
        version: '4.6.6',
      );
      writePackage(
        'node_modules/@deepseek-ai/dsh/node_modules/$dependent/node_modules/'
        'ms/package.json',
        name: 'ms',
        version: '2.1.3',
      );
    }
    // A subpath manifest such as zod's v4 descriptor has no name/version and
    // is not a package copy.
    writeFile(
      'node_modules/@deepseek-ai/dsh/node_modules/a/node_modules/zod/v4/'
          'package.json',
      '{"type":"module"}',
    );
    writeFile(
      'node_modules/@deepseek-ai/dsh/node_modules/a/node_modules/zod/v4/'
          'core/index.d.ts',
      'export type Core = string;',
    );
    writeFile(
      'node_modules/@deepseek-ai/dsh/node_modules/a/node_modules/zod/'
          'index.js.map',
      '{"version":3}',
    );
    writeFile(
      'node_modules/@deepseek-ai/dsh/node_modules/a/node_modules/zod/'
      'index.js',
    );
    // Manifests are data from the npm registry, not from the app; a name that
    // could break out of the guest command is not a hoist candidate.
    writeFile(
      'node_modules/@deepseek-ai/dsh/node_modules/evil/package.json',
      '{"name":"evil; rm -rf /","version":"1.0.0"}',
    );
    writeFile(
      'node_modules/@deepseek-ai/dsh/node_modules/broken/package.json',
      'not json',
    );
  }

  group('scanNpmTree', () {
    test('counts files, real manifests and development metadata', () async {
      buildTree();
      final snapshot = await scanNpmTree(nodeModules);

      expect(snapshot.files, 12);
      expect(snapshot.packageManifests, 6);
      expect(snapshot.sourceMaps, 1);
      expect(snapshot.typeDeclarations, 1);
      expect(snapshot.packageCopies, <String, int>{
        '@deepseek-ai/dsh@0.2.2-rc.5': 1,
        'ms@2.1.3': 2,
        'zod@4.6.6': 3,
      });
      expect(
        snapshot.topLevelSpecs,
        containsAll(<String>['@deepseek-ai/dsh@0.2.2-rc.5', 'zod@4.6.6']),
      );
      expect(snapshot.duplicatePackages, 2);
      expect(snapshot.excessCopies, 3);
      expect(snapshot.largestDuplicate, 'zod@4.6.6 x3');
    });

    test('an empty directory is an empty snapshot', () async {
      nodeModules.createSync(recursive: true);
      final snapshot = await scanNpmTree(nodeModules);
      expect(snapshot.files, 0);
      expect(snapshot.packageManifests, 0);
      expect(snapshot.excessCopies, 0);
      expect(snapshot.largestDuplicate, isNull);
    });

    test('describeNpmTree names the largest duplicate', () async {
      buildTree();
      final snapshot = await scanNpmTree(nodeModules);
      final description = describeNpmTree(snapshot);
      expect(description, contains('12 files'));
      expect(description, contains('6 package manifests'));
      expect(description, contains('2 duplicated packages'));
      expect(description, contains('3 extra copies'));
      expect(description, contains('zod@4.6.6 x3'));
    });
  });

  group('hoistCandidates', () {
    test('sorts by copies and skips packages below the copy floor', () {
      const snapshot = NpmTreeSnapshot(
        files: 0,
        packageManifests: 0,
        sourceMaps: 0,
        typeDeclarations: 0,
        packageCopies: <String, int>{
          'zod@4.6.6': 68,
          'ms@2.1.3': 5,
          'once@1.4.0': 2,
        },
      );
      expect(hoistCandidates(snapshot, minimumExcessCopies: 1), <String>[
        'zod@4.6.6',
        'ms@2.1.3',
      ]);
    });

    test('does not hoist a spec that already sits at the top level', () {
      const snapshot = NpmTreeSnapshot(
        files: 0,
        packageManifests: 0,
        sourceMaps: 0,
        typeDeclarations: 0,
        packageCopies: <String, int>{'zod@4.6.6': 5, 'ms@2.1.3': 4},
        topLevelSpecs: <String>{'zod@4.6.6'},
      );
      expect(hoistCandidates(snapshot, minimumExcessCopies: 1), <String>[
        'ms@2.1.3',
      ]);
    });

    test('keeps only the most common version of one package', () {
      const snapshot = NpmTreeSnapshot(
        files: 0,
        packageManifests: 0,
        sourceMaps: 0,
        typeDeclarations: 0,
        packageCopies: <String, int>{
          'zod@4.6.6': 5,
          'zod@4.6.7': 4,
          'ms@2.1.3': 4,
        },
      );
      expect(hoistCandidates(snapshot, minimumExcessCopies: 1), <String>[
        'zod@4.6.6',
        'ms@2.1.3',
      ]);
    });

    test('caps the number of specs', () {
      const snapshot = NpmTreeSnapshot(
        files: 0,
        packageManifests: 0,
        sourceMaps: 0,
        typeDeclarations: 0,
        packageCopies: <String, int>{'a@1.0.0': 10, 'b@1.0.0': 9, 'c@1.0.0': 8},
      );
      expect(
        hoistCandidates(snapshot, minimumExcessCopies: 1, maximumCandidates: 2),
        <String>['a@1.0.0', 'b@1.0.0'],
      );
    });

    test('does not pay for the npm pass below the excess threshold', () {
      const snapshot = NpmTreeSnapshot(
        files: 0,
        packageManifests: 0,
        sourceMaps: 0,
        typeDeclarations: 0,
        packageCopies: <String, int>{'zod@4.6.6': 8},
      );
      // Seven extra copies are below the default eight-copy threshold.
      expect(hoistCandidates(snapshot), isEmpty);
      const justEnough = NpmTreeSnapshot(
        files: 0,
        packageManifests: 0,
        sourceMaps: 0,
        typeDeclarations: 0,
        packageCopies: <String, int>{'zod@4.6.6': 9},
      );
      expect(hoistCandidates(justEnough), <String>['zod@4.6.6']);
    });

    test('returns nothing when no package reaches the copy floor', () {
      const snapshot = NpmTreeSnapshot(
        files: 0,
        packageManifests: 0,
        sourceMaps: 0,
        typeDeclarations: 0,
        packageCopies: <String, int>{'zod@4.6.6': 2},
      );
      expect(hoistCandidates(snapshot, minimumExcessCopies: 1), isEmpty);
    });
  });

  group('pruneDevMetadata', () {
    test('deletes maps and declarations and keeps runtime files', () async {
      buildTree();
      final result = await pruneDevMetadata(nodeModules);

      expect(result.files, 2);
      expect(result.bytes, greaterThan(0));
      expect(
        File(
          p.join(
            temporary.path,
            'node_modules',
            '@deepseek-ai',
            'dsh',
            'node_modules',
            'a',
            'node_modules',
            'zod',
            'index.js.map',
          ),
        ).existsSync(),
        isFalse,
      );
      expect(
        File(
          p.join(
            temporary.path,
            'node_modules',
            '@deepseek-ai',
            'dsh',
            'node_modules',
            'a',
            'node_modules',
            'zod',
            'v4',
            'core',
            'index.d.ts',
          ),
        ).existsSync(),
        isFalse,
      );
      expect(
        File(
          p.join(
            temporary.path,
            'node_modules',
            '@deepseek-ai',
            'dsh',
            'node_modules',
            'a',
            'node_modules',
            'zod',
            'index.js',
          ),
        ).existsSync(),
        isTrue,
      );
      // The second pass has nothing left to remove.
      expect((await pruneDevMetadata(nodeModules)).files, 0);
    });

    test('describeNpmPrune summarises a pass and hides an empty one', () async {
      buildTree();
      final result = await pruneDevMetadata(nodeModules);
      expect(describeNpmPrune(result), contains('pruned 2 development files'));
      final second = await pruneDevMetadata(nodeModules);
      expect(describeNpmPrune(second), isNull);
    });
  });

  group('dshBinPathFromManifest', () {
    test('reads a string bin and a named bin map', () {
      expect(
        dshBinPathFromManifest(<String, dynamic>{'bin': 'lib/bin.js'}),
        'lib/bin.js',
      );
      expect(
        dshBinPathFromManifest(<String, dynamic>{
          'bin': <String, dynamic>{'dsh': './lib/bin.js'},
        }),
        'lib/bin.js',
      );
      expect(
        dshBinPathFromManifest(<String, dynamic>{
          'bin': <String, dynamic>{'cli': 'cli.js'},
        }),
        'cli.js',
      );
    });

    test('rejects unsafe or missing paths', () {
      expect(dshBinPathFromManifest(null), isNull);
      expect(dshBinPathFromManifest(<String, dynamic>{}), isNull);
      expect(
        dshBinPathFromManifest(<String, dynamic>{'bin': '../../etc/passwd'}),
        isNull,
      );
      expect(
        dshBinPathFromManifest(<String, dynamic>{'bin': '/bin/sh'}),
        isNull,
      );
      expect(
        dshBinPathFromManifest(<String, dynamic>{
          'bin': <String, dynamic>{'other': 'x.js', 'another': 'y.js'},
        }),
        isNull,
      );
    });
  });

  group('guest command safety', () {
    test('accepts ordinary and scoped package names', () {
      expect(isSafeNpmName('zod'), isTrue);
      expect(isSafeNpmName('@deepseek-ai/dsh'), isTrue);
      expect(isSafeNpmName('@scope/pkg.name'), isTrue);
    });

    test('rejects shell metacharacters, whitespace and quotes', () {
      for (final name in <String>[
        'evil; rm -rf /',
        'pkg name',
        'pkg\nname',
        r'pkg$(id)',
        'pkg`id`',
        'pkg"name',
        "pkg'name",
        'pkg|cat',
        'pkg&',
      ]) {
        expect(isSafeNpmName(name), isFalse, reason: name);
      }
    });

    test('accepts semver versions and rejects command syntax', () {
      expect(isSafeNpmVersion('4.6.6'), isTrue);
      expect(isSafeNpmVersion('0.2.2-rc.5'), isTrue);
      expect(isSafeNpmVersion('1.0.0+build.1'), isTrue);
      for (final version in <String>[
        '1.0.0; rm -rf /',
        '1.0.0 --force',
        r'1.0.0$(id)',
        '',
      ]) {
        expect(isSafeNpmVersion(version), isFalse, reason: version);
      }
    });
  });
}
