// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only
//
// Download mirrors for the Android local environment.
//
// The guest runs behind whatever network the phone has, and `ports.ubuntu.com`
// plus `nodejs.org` are frequently unreachable or very slow from mainland
// China. Cuplivo solved the same problem by probing mirrors and rewriting the
// guest's apt sources; this file keeps that approach: ordered candidate lists
// and one racing picker. Everything is a pure function so the choice can be
// tested without a phone.

import 'dart:async';

/// The Ubuntu archive base a guest of [arch] needs.
///
/// Ubuntu publishes amd64 under `/ubuntu` and every other architecture under
/// `/ubuntu-ports`. The returned bases are plain HTTP on purpose: a fresh
/// ubuntu-base image may not have `ca-certificates` yet, and the first
/// `apt-get update` runs before it is installed. Package signatures are still
/// verified by apt, so transport is not the trust anchor.
List<Uri> ubuntuAptMirrors(String arch) {
  final path = arch == 'amd64' ? 'ubuntu' : 'ubuntu-ports';
  final hosts = <String>[
    arch == 'amd64' ? 'http://archive.ubuntu.com' : 'http://ports.ubuntu.com',
    'http://mirrors.tuna.tsinghua.edu.cn',
    'http://mirrors.ustc.edu.cn',
    'http://mirrors.aliyun.com',
    'http://mirrors.cloud.tencent.com',
    'http://repo.huaweicloud.com',
  ];
  final mirrors = <Uri>[];
  for (final host in hosts) {
    final uri = Uri.tryParse('$host/$path/');
    if (uri != null) mirrors.add(uri);
  }
  return List<Uri>.unmodifiable(mirrors);
}

/// Mirrors of Ubuntu's `cdimage.ubuntu.com` tree, which also hosts the
/// `ubuntu-base` archives the local deployment extracts.
///
/// Tsinghua, USTC and Huawei carry the complete `ubuntu-cdimage` directory;
/// the official host is first so a healthy network keeps using the source of
/// truth. The downloader probes the list and falls back on failure.
List<Uri> ubuntuRootfsMirrors(Uri officialDownload) {
  final path = officialDownload.path;
  final mirrors = <Uri>[
    officialDownload,
    officialDownload.replace(
      host: 'mirrors.tuna.tsinghua.edu.cn',
      path: '/ubuntu-cdimage$path',
    ),
    officialDownload.replace(
      host: 'repo.huaweicloud.com',
      path: '/ubuntu-cdimage$path',
    ),
    officialDownload.replace(
      host: 'mirrors.ustc.edu.cn',
      path: '/ubuntu-cdimage$path',
    ),
  ];
  return _unique(mirrors);
}

/// Candidate release directories to read the Ubuntu base index from.
///
/// Discovery is the first network step of a deployment, so it uses the same
/// mirror hosts as the archive download. The official directory stays first;
/// the mirrors are tried concurrently, so a blocked host costs nothing.
List<Uri> ubuntuReleaseBases(String series) => _unique(<Uri>[
  Uri.parse('https://cdimage.ubuntu.com/ubuntu-base/releases/$series/release/'),
  Uri.parse(
    'https://repo.huaweicloud.com/ubuntu-cdimage/ubuntu-base/releases/'
    '$series/release/',
  ),
  Uri.parse(
    'https://mirrors.ustc.edu.cn/ubuntu-cdimage/ubuntu-base/releases/'
    '$series/release/',
  ),
  Uri.parse(
    'https://mirrors.tuna.tsinghua.edu.cn/ubuntu-cdimage/ubuntu-base/releases/'
    '$series/release/',
  ),
]);

/// Candidate bases for Node.js' `dist` directory.
///
/// The layouts are byte-identical to `nodejs.org/dist`, including
/// `index.json` and `SHASUMS256.txt`, so the same parser works on all three.
List<Uri> nodeDistMirrors() => <Uri>[
  Uri.parse('https://nodejs.org/dist/'),
  Uri.parse('https://npmmirror.com/mirrors/node/'),
  Uri.parse('https://mirrors.huaweicloud.com/nodejs/'),
  Uri.parse('https://mirrors.cloud.tencent.com/nodejs-release/'),
];

/// Candidate npm registries. `npmmirror.com` is a complete read-through
/// mirror, so `npm install -g @deepseek-ai/dsh` works against it.
List<Uri> npmRegistryMirrors() => <Uri>[
  Uri.parse('https://registry.npmjs.org/'),
  Uri.parse('https://registry.npmmirror.com/'),
];

/// Probes one mirror URL.
typedef MirrorProbe = Future<bool> Function(Uri uri);

/// Returns the first [candidates] entry whose probe succeeds, or null.
///
/// All probes run concurrently so a dead first candidate does not add its
/// timeout to the total; the first success wins, which is also the fastest
/// reachable mirror in practice. Candidates are attempted once each.
Future<Uri?> firstReachable(
  List<Uri> candidates, {
  required MirrorProbe probe,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final unique = _unique(candidates);
  if (unique.isEmpty) return null;
  final completer = Completer<Uri?>();
  var pending = unique.length;
  for (final uri in unique) {
    unawaited(
      _probeOne(uri, probe, timeout).then((reachable) {
        if (reachable && !completer.isCompleted) {
          completer.complete(uri);
        }
        pending--;
        if (pending == 0 && !completer.isCompleted) completer.complete(null);
      }),
    );
  }
  return completer.future;
}

Future<bool> _probeOne(Uri uri, MirrorProbe probe, Duration timeout) async {
  try {
    return await probe(uri).timeout(timeout);
  } on Object {
    return false;
  }
}

/// Returns the first `(uri, body)` pair whose fetch succeeds, or null.
///
/// Used for small metadata documents such as Node.js' `index.json` or an npm
/// registry root, where the first working mirror is good enough.
Future<(Uri, String)?> firstFetched(
  List<Uri> candidates, {
  required Future<String> Function(Uri uri) fetch,
  Duration timeout = const Duration(seconds: 10),
}) async {
  final unique = _unique(candidates);
  if (unique.isEmpty) return null;
  final completer = Completer<(Uri, String)?>();
  var pending = unique.length;
  for (final uri in unique) {
    unawaited(
      _fetchOne(uri, fetch, timeout).then((body) {
        if (body != null && !completer.isCompleted) {
          completer.complete((uri, body));
        }
        pending--;
        if (pending == 0 && !completer.isCompleted) completer.complete(null);
      }),
    );
  }
  return completer.future;
}

Future<String?> _fetchOne(
  Uri uri,
  Future<String> Function(Uri uri) fetch,
  Duration timeout,
) async {
  try {
    return await fetch(uri).timeout(timeout);
  } on Object {
    return null;
  }
}

List<Uri> _unique(List<Uri> uris) {
  final seen = <String>{};
  return <Uri>[
    for (final uri in uris)
      if (seen.add(uri.toString())) uri,
  ];
}
