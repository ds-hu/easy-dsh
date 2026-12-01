// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:test/test.dart';

/// A real address is a long base32-ish string after `tc`; the parser only
/// checks the shape, so these can be short but must be long enough.
const String _address =
    'tc4f0a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7';

void main() {
  group('Invite.parse', () {
    test('reads a bare address', () {
      expect(Invite.parse(_address).address, _address);
      expect(Invite.parse(_address).label, isNull);
    });

    test('ignores surrounding whitespace and newlines', () {
      expect(Invite.parse('\n  $_address  \n').address, _address);
    });

    test('finds the address inside a pasted command line', () {
      final parsed = Invite.parse('tailcat forward $_address 18080:13080');
      expect(parsed.address, _address);
    });

    test('does not swallow the trailing punctuation of a sentence', () {
      final parsed = Invite.parse('Use $_address, then open the browser.');
      expect(parsed.address, _address);
    });

    test('reads the JSON payload of a richer QR code', () {
      final parsed = Invite.parse(
        '{"v":1,"address":"$_address","name":"Studio Mac"}',
      );
      expect(parsed.address, _address);
      expect(parsed.label, 'Studio Mac');
    });

    test('reads an easydsh:// pairing link', () {
      final parsed = Invite.parse('easydsh://pair?address=$_address&name=Desk');
      expect(parsed.address, _address);
      expect(parsed.label, 'Desk');
    });

    test('rejects a wrapped payload with an implausible address', () {
      for (final input in <String>[
        '{"v":1,"address":"http://example.com"}',
        'easydsh://pair?address=not-an-address',
      ]) {
        expect(
          () => Invite.parse(input),
          throwsA(
            isA<InviteException>().having(
              (error) => error.problem,
              'problem',
              InviteProblem.malformed,
            ),
          ),
          reason: input,
        );
      }
    });

    test('rejects empty input', () {
      expect(
        () => Invite.parse('   '),
        throwsA(
          isA<InviteException>().having(
            (error) => error.problem,
            'problem',
            InviteProblem.empty,
          ),
        ),
      );
    });

    test('rejects text without an address', () {
      expect(
        () => Invite.parse('hello there'),
        throwsA(
          isA<InviteException>().having(
            (error) => error.problem,
            'problem',
            InviteProblem.noAddress,
          ),
        ),
      );
    });

    test('rejects a too-short candidate', () {
      expect(
        () => Invite.parse('tc1234'),
        throwsA(
          isA<InviteException>().having(
            (error) => error.problem,
            'problem',
            InviteProblem.malformed,
          ),
        ),
      );
    });

    test('never prints the address', () {
      expect(Invite.parse(_address).toString(), isNot(contains(_address)));
    });
  });
}
