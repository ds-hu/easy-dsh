// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:test/test.dart';

void main() {
  group('SandboxPaths constants', () {
    test('names the sandbox home and the Harness home', () {
      expect(SandboxPaths.home, '/root');
      expect(SandboxPaths.dshHome, '/root/.dsh');
    });
  });

  group('SandboxPaths.normalize', () {
    test('leaves clean absolute paths alone', () {
      expect(SandboxPaths.normalize('/root'), '/root');
      expect(SandboxPaths.normalize('/root/a.txt'), '/root/a.txt');
    });

    test('drops trailing and repeated slashes', () {
      expect(SandboxPaths.normalize('/root/'), '/root');
      expect(SandboxPaths.normalize('//root//a///'), '/root/a');
    });

    test('resolves dot segments', () {
      expect(SandboxPaths.normalize('/root/./a'), '/root/a');
      expect(SandboxPaths.normalize('/root/a/..'), '/root');
      expect(SandboxPaths.normalize('/root/../etc'), '/etc');
    });

    test('clamps dot-dot at the root', () {
      expect(SandboxPaths.normalize('/'), '/');
      expect(SandboxPaths.normalize('/..'), '/');
      expect(SandboxPaths.normalize('/../..'), '/');
      expect(SandboxPaths.normalize('/../../root'), '/root');
    });

    test('rejects relative paths', () {
      expect(() => SandboxPaths.normalize('root'), throwsArgumentError);
      expect(() => SandboxPaths.normalize(''), throwsArgumentError);
      expect(() => SandboxPaths.normalize('./root'), throwsArgumentError);
    });

    test('rejects NUL', () {
      expect(
        () => SandboxPaths.normalize('/root/\u0000x'),
        throwsArgumentError,
      );
    });
  });

  group('SandboxPaths.isWithin', () {
    test('accepts children at any depth', () {
      expect(SandboxPaths.isWithin('/root', '/root/a'), isTrue);
      expect(SandboxPaths.isWithin('/root', '/root/a/b.txt'), isTrue);
      expect(SandboxPaths.isWithin('/root/', '/root/a'), isTrue);
      expect(SandboxPaths.isWithin('/', '/root'), isTrue);
    });

    test('is strict, so a path is not inside itself', () {
      expect(SandboxPaths.isWithin('/root', '/root'), isFalse);
      expect(SandboxPaths.isWithin('/', '/'), isFalse);
    });

    test('is not fooled by a shared string prefix', () {
      expect(SandboxPaths.isWithin('/root', '/root2'), isFalse);
      expect(SandboxPaths.isWithin('/root', '/root2/a'), isFalse);
    });

    test('rejects paths that resolve outside the parent', () {
      expect(
        SandboxPaths.isWithin('/root', SandboxPaths.normalize('/root/../etc')),
        isFalse,
      );
      expect(SandboxPaths.isWithin('/root', '/root/../../etc/passwd'), isFalse);
    });

    test('rejects non-absolute paths', () {
      expect(
        () => SandboxPaths.isWithin('/root', 'etc/passwd'),
        throwsArgumentError,
      );
    });
  });

  group('SandboxPaths.join', () {
    test('appends a name or a relative path', () {
      expect(SandboxPaths.join('/root', 'notes.txt'), '/root/notes.txt');
      expect(SandboxPaths.join('/root', 'a/b'), '/root/a/b');
      expect(SandboxPaths.join('/', 'root'), '/root');
    });

    test('keeps the parent for an empty name', () {
      expect(SandboxPaths.join('/root', ''), '/root');
    });

    test('refuses traversal out of the parent', () {
      expect(() => SandboxPaths.join('/root', '../etc'), throwsArgumentError);
      expect(
        () => SandboxPaths.join('/root', 'a/../../etc'),
        throwsArgumentError,
      );
      expect(
        () => SandboxPaths.join('/root', '/etc/passwd'),
        throwsArgumentError,
      );
    });

    test('rejects names with NUL', () {
      expect(
        () => SandboxPaths.join('/root', 'bad\u0000name'),
        throwsArgumentError,
      );
    });
  });

  group('SandboxPaths.relative', () {
    test('strips the parent prefix', () {
      expect(SandboxPaths.relative('/root', '/root/a/b'), 'a/b');
      expect(SandboxPaths.relative('/', '/root/a'), 'root/a');
      expect(SandboxPaths.relative('/root', '/root/'), '');
    });

    test('refuses a child outside the parent', () {
      expect(
        () => SandboxPaths.relative('/root', '/etc/passwd'),
        throwsArgumentError,
      );
      expect(
        () => SandboxPaths.relative('/root', '/root2/a'),
        throwsArgumentError,
      );
    });
  });
}
