// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:test/test.dart';

void main() {
  group('SandboxPaths constants', () {
    test('names the one workspace and the Harness home', () {
      expect(SandboxPaths.workspace, '/workspace');
      expect(SandboxPaths.dshHome, '/root/.dsh');
    });
  });

  group('SandboxPaths.normalize', () {
    test('leaves clean absolute paths alone', () {
      expect(SandboxPaths.normalize('/workspace'), '/workspace');
      expect(SandboxPaths.normalize('/workspace/a.txt'), '/workspace/a.txt');
    });

    test('drops trailing and repeated slashes', () {
      expect(SandboxPaths.normalize('/workspace/'), '/workspace');
      expect(SandboxPaths.normalize('//workspace//a///'), '/workspace/a');
    });

    test('resolves dot segments', () {
      expect(SandboxPaths.normalize('/workspace/./a'), '/workspace/a');
      expect(SandboxPaths.normalize('/workspace/a/..'), '/workspace');
      expect(SandboxPaths.normalize('/workspace/../etc'), '/etc');
    });

    test('clamps dot-dot at the root', () {
      expect(SandboxPaths.normalize('/'), '/');
      expect(SandboxPaths.normalize('/..'), '/');
      expect(SandboxPaths.normalize('/../..'), '/');
      expect(SandboxPaths.normalize('/../../workspace'), '/workspace');
    });

    test('rejects relative paths', () {
      expect(() => SandboxPaths.normalize('workspace'), throwsArgumentError);
      expect(() => SandboxPaths.normalize(''), throwsArgumentError);
      expect(() => SandboxPaths.normalize('./workspace'), throwsArgumentError);
    });

    test('rejects NUL', () {
      expect(
        () => SandboxPaths.normalize('/workspace/\u0000x'),
        throwsArgumentError,
      );
    });
  });

  group('SandboxPaths.isWithin', () {
    test('accepts children at any depth', () {
      expect(SandboxPaths.isWithin('/workspace', '/workspace/a'), isTrue);
      expect(SandboxPaths.isWithin('/workspace', '/workspace/a/b.txt'), isTrue);
      expect(SandboxPaths.isWithin('/workspace/', '/workspace/a'), isTrue);
      expect(SandboxPaths.isWithin('/', '/workspace'), isTrue);
    });

    test('is strict, so a path is not inside itself', () {
      expect(SandboxPaths.isWithin('/workspace', '/workspace'), isFalse);
      expect(SandboxPaths.isWithin('/', '/'), isFalse);
    });

    test('is not fooled by a shared string prefix', () {
      expect(SandboxPaths.isWithin('/workspace', '/workspace2'), isFalse);
      expect(SandboxPaths.isWithin('/workspace', '/workspace2/a'), isFalse);
    });

    test('rejects paths that resolve outside the parent', () {
      expect(
        SandboxPaths.isWithin(
          '/workspace',
          SandboxPaths.normalize('/workspace/../etc'),
        ),
        isFalse,
      );
      expect(
        SandboxPaths.isWithin('/workspace', '/workspace/../../etc/passwd'),
        isFalse,
      );
    });

    test('rejects non-absolute paths', () {
      expect(
        () => SandboxPaths.isWithin('/workspace', 'etc/passwd'),
        throwsArgumentError,
      );
    });
  });

  group('SandboxPaths.join', () {
    test('appends a name or a relative path', () {
      expect(
        SandboxPaths.join('/workspace', 'notes.txt'),
        '/workspace/notes.txt',
      );
      expect(SandboxPaths.join('/workspace', 'a/b'), '/workspace/a/b');
      expect(SandboxPaths.join('/', 'workspace'), '/workspace');
    });

    test('keeps the parent for an empty name', () {
      expect(SandboxPaths.join('/workspace', ''), '/workspace');
    });

    test('refuses traversal out of the parent', () {
      expect(
        () => SandboxPaths.join('/workspace', '../etc'),
        throwsArgumentError,
      );
      expect(
        () => SandboxPaths.join('/workspace', 'a/../../etc'),
        throwsArgumentError,
      );
      expect(
        () => SandboxPaths.join('/workspace', '/etc/passwd'),
        throwsArgumentError,
      );
    });

    test('rejects names with NUL', () {
      expect(
        () => SandboxPaths.join('/workspace', 'bad\u0000name'),
        throwsArgumentError,
      );
    });
  });

  group('SandboxPaths.parentOf', () {
    test('walks one segment up', () {
      expect(SandboxPaths.parentOf('/workspace/a.txt'), '/workspace');
      expect(SandboxPaths.parentOf('/workspace/a/b'), '/workspace/a');
      expect(SandboxPaths.parentOf('/workspace/a/'), '/workspace');
    });

    test('treats the root as its own parent', () {
      expect(SandboxPaths.parentOf('/workspace'), '/');
      expect(SandboxPaths.parentOf('/'), '/');
    });
  });

  group('SandboxPaths.basename', () {
    test('returns the last segment', () {
      expect(SandboxPaths.basename('/workspace/a.txt'), 'a.txt');
      expect(SandboxPaths.basename('/workspace/a/b/'), 'b');
      expect(SandboxPaths.basename('/workspace'), 'workspace');
    });

    test('names the root', () {
      expect(SandboxPaths.basename('/'), '/');
    });
  });

  group('SandboxPaths.relative', () {
    test('strips the parent prefix', () {
      expect(SandboxPaths.relative('/workspace', '/workspace/a/b'), 'a/b');
      expect(SandboxPaths.relative('/', '/workspace/a'), 'workspace/a');
      expect(SandboxPaths.relative('/workspace', '/workspace/'), '');
    });

    test('refuses a child outside the parent', () {
      expect(
        () => SandboxPaths.relative('/workspace', '/etc/passwd'),
        throwsArgumentError,
      );
      expect(
        () => SandboxPaths.relative('/workspace', '/workspace2/a'),
        throwsArgumentError,
      );
    });
  });
}
