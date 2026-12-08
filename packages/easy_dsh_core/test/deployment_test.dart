// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:test/test.dart';

void main() {
  group('LocalRuntimeKind', () {
    test('has stable codes', () {
      expect(LocalRuntimeKind.host.code, 'host');
      expect(LocalRuntimeKind.proot.code, 'proot');
      expect(LocalRuntimeKind.ish.code, 'ish');
    });

    test('reads codes back', () {
      expect(LocalRuntimeKind.fromCode('host'), LocalRuntimeKind.host);
      expect(LocalRuntimeKind.fromCode('proot'), LocalRuntimeKind.proot);
      expect(LocalRuntimeKind.fromCode('ish'), LocalRuntimeKind.ish);
      expect(LocalRuntimeKind.fromCode('chroot'), isNull);
    });
  });

  group('LocalEnvironmentConfig', () {
    test('defaults to the host runtime on an automatic port', () {
      final config = LocalEnvironmentConfig.defaults();
      expect(config.runtime, LocalRuntimeKind.host);
      expect(config.distroId, 'host');
      expect(config.port, 0);
      expect(config.env, isEmpty);
      expect(config.environment, isEmpty);
    });

    test('round-trips through JSON', () {
      const config = LocalEnvironmentConfig(
        runtime: LocalRuntimeKind.proot,
        distroId: 'ubuntu-26.04.1',
        port: 3080,
        env: <EnvVar>[
          EnvVar(name: 'FOO', value: 'bar'),
          EnvVar(name: 'OPENAI_API_KEY', value: 'sk-test'),
        ],
        withOffice: true,
      );
      final decoded = LocalEnvironmentConfig.fromJson(config.toJson());
      expect(decoded.runtime, LocalRuntimeKind.proot);
      expect(decoded.distroId, 'ubuntu-26.04.1');
      expect(decoded.port, 3080);
      expect(decoded.env, config.env);
      expect(decoded.environment, {'FOO': 'bar', 'OPENAI_API_KEY': 'sk-test'});
      expect(decoded.withOffice, isTrue);
    });

    test('freezes the decoded environment', () {
      final decoded = LocalEnvironmentConfig.fromJson(
        LocalEnvironmentConfig.defaults().toJson(),
      );
      expect(
        () => decoded.env.add(const EnvVar(name: 'A', value: '1')),
        throwsUnsupportedError,
      );
    });

    test('uses the host runtime when the field is absent', () {
      final config = LocalEnvironmentConfig.fromJson(<String, Object?>{
        'distro_id': 'ubuntu-26.04.1',
        'port': 3080,
      });
      expect(config.runtime, LocalRuntimeKind.host);
      expect(config.distroId, 'ubuntu-26.04.1');
      expect(config.port, 3080);
    });

    test('treats a missing document as the defaults', () {
      final config = LocalEnvironmentConfig.fromJson(null);
      expect(config.runtime, LocalRuntimeKind.host);
      expect(config.port, 0);
    });

    test('rejects a bad document', () {
      expect(
        () => LocalEnvironmentConfig.fromJson('not a config'),
        throwsFormatException,
      );
      expect(
        () => LocalEnvironmentConfig.fromJson(<String, Object?>{
          'runtime': LocalRuntimeKind.proot,
        }),
        throwsFormatException,
      );
      expect(
        () => LocalEnvironmentConfig.fromJson(<String, Object?>{'runtime': 3}),
        throwsFormatException,
      );
      expect(
        () => LocalEnvironmentConfig.fromJson(<String, Object?>{
          'runtime': 'proot',
          'distro_id': 5,
        }),
        throwsFormatException,
      );
      expect(
        () => LocalEnvironmentConfig.fromJson(<String, Object?>{
          'runtime': 'proot',
          'port': 'auto',
        }),
        throwsFormatException,
      );
      expect(
        () => LocalEnvironmentConfig.fromJson(<String, Object?>{
          'runtime': 'proot',
          'port': 70000,
        }),
        throwsFormatException,
      );
      expect(
        () => LocalEnvironmentConfig.fromJson(<String, Object?>{
          'runtime': 'proot',
          'port': -1,
        }),
        throwsFormatException,
      );
      expect(
        () => LocalEnvironmentConfig.fromJson(<String, Object?>{
          'runtime': 'proot',
          'env': 'FOO=bar',
        }),
        throwsFormatException,
      );
      expect(
        () => LocalEnvironmentConfig.fromJson(<String, Object?>{
          'runtime': 'proot',
          'env': [
            <String, Object?>{'name': 'FOO'},
          ],
        }),
        throwsFormatException,
      );
    });

    test('validates ports', () {
      expect(LocalEnvironmentConfig.isValidPort(0), isTrue);
      expect(LocalEnvironmentConfig.isValidPort(1), isTrue);
      expect(LocalEnvironmentConfig.isValidPort(65535), isTrue);
      expect(LocalEnvironmentConfig.isValidPort(-1), isFalse);
      expect(LocalEnvironmentConfig.isValidPort(65536), isFalse);
    });

    test('drops invalid variables and lets later ones win', () {
      const config = LocalEnvironmentConfig(
        runtime: LocalRuntimeKind.host,
        distroId: 'host',
        port: 0,
        env: <EnvVar>[
          EnvVar(name: 'FOO', value: 'first'),
          EnvVar(name: 'FOO', value: 'second'),
          EnvVar(name: 'PATH', value: '/usr/bin'),
          EnvVar(name: 'HOME', value: '/root'),
          EnvVar(name: 'BAD', value: 'a=b'),
          EnvVar(name: '', value: 'value'),
          EnvVar(name: 'GOOD', value: 'yes'),
        ],
      );
      expect(config.environment, {'FOO': 'second', 'GOOD': 'yes'});
    });

    test('copies with replaced fields', () {
      final config = LocalEnvironmentConfig.defaults().copyWith(
        runtime: LocalRuntimeKind.ish,
        distroId: 'alpine-3.24',
        port: 3080,
        env: const <EnvVar>[EnvVar(name: 'A', value: '1')],
        withOffice: true,
      );
      expect(config.runtime, LocalRuntimeKind.ish);
      expect(config.distroId, 'alpine-3.24');
      expect(config.port, 3080);
      expect(config.environment, {'A': '1'});
      expect(config.withOffice, isTrue);
    });

    test('encodes the runtime as its stable code', () {
      final json = const LocalEnvironmentConfig(
        runtime: LocalRuntimeKind.ish,
        distroId: 'alpine-3.24',
        port: 0,
      ).toJson();
      expect(json['runtime'], 'ish');
      expect(json['distro_id'], 'alpine-3.24');
      expect(json['port'], 0);
      expect(json['env'], isEmpty);
    });
  });
}
