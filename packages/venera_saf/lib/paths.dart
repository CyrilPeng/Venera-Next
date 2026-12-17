// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 VeneraNext contributors

import 'dart:io';

// Keep stored document IDs usable by non-Flutter storage/recovery tools.
const safPrefix = 'android://';

bool isSafPath(String path) => path.startsWith(safPrefix);

String safPath(String path) {
  if (!isSafPath(path) || path.contains('\u0000')) {
    throw FileSystemException('Invalid document-provider path', path);
  }
  while (path.endsWith('/') && path.length > safPrefix.length) {
    path = path.substring(0, path.length - 1);
  }
  return path;
}
