// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/local/ubuntu_release.dart';
import 'package:flutter_test/flutter_test.dart';

/// Release-manifest parsing lives in `easy_dsh_core`; what stays Android-only
/// is the mapping from the device ABI to the Ubuntu/Node build names.
void main() {
  group('Ubuntu arch mapping', () {
    test('maps Android ABIs to Ubuntu base architectures', () {
      expect(UbuntuBaseArch.forAbi('arm64-v8a'), UbuntuBaseArch.arm64);
      expect(UbuntuBaseArch.forAbi('armeabi-v7a'), UbuntuBaseArch.armhf);
      expect(UbuntuBaseArch.forAbi('x86_64'), UbuntuBaseArch.amd64);
      expect(UbuntuBaseArch.forAbi('riscv64'), isNull);
      expect(UbuntuBaseArch.forAbi(''), isNull);
    });

    test('accepts the publisher and alias spellings', () {
      expect(UbuntuBaseArch.forAbi('arm64'), UbuntuBaseArch.arm64);
      expect(UbuntuBaseArch.forAbi('aarch64'), UbuntuBaseArch.arm64);
      expect(UbuntuBaseArch.forAbi('armhf'), UbuntuBaseArch.armhf);
      expect(UbuntuBaseArch.forAbi('amd64'), UbuntuBaseArch.amd64);
      expect(UbuntuBaseArch.forAbi('x64'), UbuntuBaseArch.amd64);
    });

    test('only 64-bit guests have an official Node.js Linux build', () {
      expect(UbuntuBaseArch.arm64.nodeArch, 'arm64');
      expect(UbuntuBaseArch.amd64.nodeArch, 'x64');
      expect(UbuntuBaseArch.armhf.nodeArch, isNull);
    });

    test('names the Debian multiarch directory for each guest', () {
      expect(UbuntuBaseArch.arm64.multiarchTriplet, 'aarch64-linux-gnu');
      expect(UbuntuBaseArch.armhf.multiarchTriplet, 'arm-linux-gnueabihf');
      expect(UbuntuBaseArch.amd64.multiarchTriplet, 'x86_64-linux-gnu');
    });

    test('keeps the publisher strings used in archive file names', () {
      expect(UbuntuBaseArch.arm64.label, 'arm64');
      expect(UbuntuBaseArch.armhf.label, 'armhf');
      expect(UbuntuBaseArch.amd64.label, 'amd64');
    });
  });

  group('size label', () {
    test('formats approximate sizes for the picker', () {
      expect(approximateSize(35094845), '~33 MB');
      expect(approximateSize(29865086), '~28 MB');
      expect(approximateSize(1024), '~1 KB');
      expect(approximateSize(512), '~1 KB');
      expect(approximateSize(2 * 1024 * 1024 * 1024), '~2.0 GB');
    });
  });
}
