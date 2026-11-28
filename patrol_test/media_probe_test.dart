// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// Probe: can the app process read the handoff rendezvous files at all?
//
// The alice_banking_test polls for a file the host pushes over adb, and the
// poll timed out even though the file was demonstrably present with the right
// content and permissions. This probe isolates the one variable: the app
// process's own view of the media dir.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:patrol/patrol.dart';

const _mediaOutDir =
    '/sdcard/Android/media/com.bank8.ebank/additional_test_output';

void main() {
  patrolTest('probe the media dir visibility', ($) async {
    // 0. What paths does the app actually see?
    final ext = await getExternalStorageDirectory();
    final app = await getApplicationSupportDirectory();
    final docs = await getApplicationDocumentsDirectory();
    final temp = await getTemporaryDirectory();
    // ignore: avoid_print
    print('probe: externalStorage = ${ext?.path}');
    // ignore: avoid_print
    print('probe: appSupport     = ${app.path}');
    // ignore: avoid_print
    print('probe: appDocuments   = ${docs.path}');
    // ignore: avoid_print
    print('probe: temporary      = ${temp.path}');

    // 1. Does the directory exist and list?
    final dir = Directory(_mediaOutDir);
    final mediaExists = await dir.exists();
    // ignore: avoid_print
    print('probe: media dir exists = $mediaExists');

    final entries = await dir.list().toList();
    // ignore: avoid_print
    print('probe: ${entries.length} entries: '
        '${entries.map((e) => e.path.split('/').last).join(', ')}');

    // 2. Read every file that is there and report its content.
    for (final e in entries) {
      if (e is File) {
        try {
          final text = await e.readAsString();
          // ignore: avoid_print
          print('probe: ${e.path.split('/').last} -> ${text.length} chars: '
              '${text.length > 80 ? text.substring(0, 80) : text}');
        } catch (err) {
          // ignore: avoid_print
          print('probe: ${e.path.split('/').last} READ FAILED: $err');
        }
      }
    }

    // 3. Write then read back - the write half of the rendezvous.
    final probe = File('$_mediaOutDir/probe.json');
    await probe.writeAsString(jsonEncode({'ok': true}));
    final back = await probe.readAsString();
    expect(back, contains('ok'), reason: 'the write must be readable back');
    await probe.delete();
  });
}
