// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:test/test.dart';

void main() {
  group('EnvVar.validateName', () {
    test('accepts POSIX names', () {
      expect(EnvVar.validateName('FOO'), isNull);
      expect(EnvVar.validateName('_PRIVATE'), isNull);
      expect(EnvVar.validateName('A1_B2'), isNull);
      expect(EnvVar.validateName('dsh_home'), isNull);
    });

    test('rejects empty names', () {
      expect(EnvVar.validateName(''), EnvVarProblem.emptyName);
      expect(EnvVar.validateName('   '), EnvVarProblem.emptyName);
    });

    test('rejects names that are not identifiers', () {
      expect(EnvVar.validateName('1FOO'), EnvVarProblem.invalidName);
      expect(EnvVar.validateName('FOO-BAR'), EnvVarProblem.invalidName);
      expect(EnvVar.validateName('FOO BAR'), EnvVarProblem.invalidName);
      expect(EnvVar.validateName('FOO=BAR'), EnvVarProblem.invalidName);
    });

    test('rejects the names the runtime owns', () {
      expect(EnvVar.validateName('PATH'), EnvVarProblem.reservedName);
      expect(EnvVar.validateName('HOME'), EnvVarProblem.reservedName);
      expect(EnvVar.validateName('DSH_HOME'), EnvVarProblem.reservedName);
    });
  });

  group('EnvVar.validateValue', () {
    test('accepts ordinary values', () {
      expect(EnvVar.validateValue('bar'), isNull);
      expect(EnvVar.validateValue('a b c'), isNull);
      expect(EnvVar.validateValue('/usr/local/bin'), isNull);
    });

    test('rejects empty values', () {
      expect(EnvVar.validateValue(''), EnvVarProblem.emptyValue);
    });

    test('rejects values an environment entry cannot carry', () {
      expect(EnvVar.validateValue('a=b'), EnvVarProblem.invalidValue);
      expect(EnvVar.validateValue('a\u0000b'), EnvVarProblem.invalidValue);
    });
  });

  group('EnvVar.looksSecret', () {
    test('recognises credential-looking names', () {
      for (final name in <String>[
        'OPENAI_API_KEY',
        'GITHUB_TOKEN',
        'DB_PASSWORD',
        'CLIENT_SECRET',
        'SSH_AUTH_SOCK',
        'PERSONAL_PAT',
        'DSH_CREDENTIAL',
        'PASS',
        'KEY',
      ]) {
        expect(
          EnvVar(name: name, value: 'x').looksSecret,
          isTrue,
          reason: name,
        );
      }
    });

    test('leaves ordinary names alone', () {
      for (final name in <String>[
        'PATH',
        'HOME',
        'DSH_HOME',
        'API_URL',
        'LOG_LEVEL',
        'AUTHOR',
      ]) {
        expect(
          EnvVar(name: name, value: 'x').looksSecret,
          isFalse,
          reason: name,
        );
      }
    });

    test('is case-insensitive', () {
      expect(EnvVar(name: 'openai_api_key', value: 'x').looksSecret, isTrue);
    });
  });

  group('EnvVar JSON and equality', () {
    test('round-trips through JSON', () {
      const variable = EnvVar(name: 'OPENAI_API_KEY', value: 'sk-test');
      final decoded = EnvVar.fromJson(variable.toJson());
      expect(decoded, variable);
      expect(decoded.name, 'OPENAI_API_KEY');
      expect(decoded.value, 'sk-test');
    });

    test('compares by name and value', () {
      expect(
        const EnvVar(name: 'A', value: '1'),
        const EnvVar(name: 'A', value: '1'),
      );
      expect(
        const EnvVar(name: 'A', value: '1'),
        isNot(const EnvVar(name: 'A', value: '2')),
      );
      expect(
        const EnvVar(name: 'A', value: '1').hashCode,
        const EnvVar(name: 'A', value: '1').hashCode,
      );
    });

    test('rejects malformed documents', () {
      expect(() => EnvVar.fromJson('A'), throwsFormatException);
      expect(() => EnvVar.fromJson(<String, Object?>{}), throwsFormatException);
      expect(
        () => EnvVar.fromJson(<String, Object?>{'name': 'A'}),
        throwsFormatException,
      );
      expect(
        () => EnvVar.fromJson(<String, Object?>{'name': 'A', 'value': 1}),
        throwsFormatException,
      );
    });

    test('redacts a secret value in toString', () {
      expect(
        const EnvVar(name: 'OPENAI_API_KEY', value: 'sk-secret').toString(),
        isNot(contains('sk-secret')),
      );
    });
  });
}
