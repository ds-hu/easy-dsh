// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:path/path.dart' as p;

/// The npm package that gives DSH its Office preview.
///
/// LibreOffice compiled to WebAssembly, ~146 MB unpacked. It is optional: the
/// app never installs it unless the user asks, and DSH answers a `.docx` or
/// `.pptx` preview with "文档预览不可用" when it is missing, because its office
/// kit finds no engine.
const String docToolsPackage = '@deepseek-ai/libreoffice-kit-wasm';

/// What npm installs: the package at the `latest` tag, like DSH itself.
const String docToolsSpec = '$docToolsPackage@latest';

/// Where the package sits inside an npm `node_modules` tree.
String get _packagePath => p.join('@deepseek-ai', 'libreoffice-kit-wasm');

/// Whether the `node_modules` directory at [nodeModules] holds [docToolsPackage].
///
/// A runtime whose tree is a directory on this device can answer with one
/// stat; one whose tree lives inside a guest image has to remember the answer
/// instead (the iSH runtime does).
Future<bool> hasDocTools(Directory nodeModules) =>
    Directory(p.join(nodeModules.path, _packagePath)).exists();
