// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// Statement download and save (APP-6). A statement is saved to the device, so
// the parts that decide WHAT is saved - the filename, the size guard, the
// content sniff and the URL check - are checked here without a network.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:ebank/statement_download.dart';

Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));

Uint8List _pdf() => Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 0x2d, 0x31]);

void main() {
  group('statement download (APP-6)', () {
    test('a PDF response is a statement, a JSON envelope is not', () {
      expect(looksLikeStatement(_pdf(), 'application/pdf'), isTrue);
      expect(looksLikeStatement(_pdf(), null), isTrue);
      expect(
          looksLikeStatement(
              _bytes('{"error":"not found"}'),
              'application/'
              'json'),
          isFalse);
      expect(
          looksLikeStatement(_bytes('{"error":"not found"}'), null), isFalse);
      // A JSON content type is refused even when the bytes look unusual.
      expect(looksLikeStatement(_pdf(), 'application/json'), isFalse);
      expect(looksLikeStatement(Uint8List(0), 'application/pdf'), isFalse);
    });

    test('the filename carries the period and date and is filesystem safe', () {
      expect(
        statementFileName(period: 'January 2026', date: '2026-01-31'),
        'January-2026-2026-01-31.pdf',
      );
      expect(
        statementFileName(period: '../etc/passwd', date: '2026-01-31'),
        '..-etc-passwd-2026-01-31.pdf',
      );
      expect(
        statementFileName(period: 'Q1: 2026?', date: '2026.'),
        'Q1-2026-2026.pdf',
      );
      expect(statementFileName(), 'statement.pdf');
      expect(
        statementFileName(period: 'Export', contentType: 'text/csv'),
        'Export.csv',
      );
      expect(
        statementFileName(
            period: 'Data',
            contentType: 'application/octet'
                '-stream'),
        'Data.bin',
      );
    });

    test('a signed URL is fetched and becomes a saveable download', () async {
      final download = await fetchStatement(
        signedUrl: 'https://storage.example/sign?x=1',
        period: 'January 2026',
        date: '2026-01-31',
        fetch: (url) async =>
            StatementFetchResult(bytes: _pdf(), contentType: 'application/pdf'),
      );
      expect(download.fileName, 'January-2026-2026-01-31.pdf');
      expect(download.contentType, 'application/pdf');
      expect(download.sizeBytes, 6);
    });

    test('a failed or non-statement fetch is refused, not saved', () async {
      await expectLater(
        fetchStatement(
          signedUrl: 'https://storage.example/sign',
          period: null,
          date: null,
          fetch: (url) async => null,
        ),
        throwsA(isA<StatementDownloadException>()),
      );
      await expectLater(
        fetchStatement(
          signedUrl: 'https://storage.example/sign',
          period: null,
          date: null,
          fetch: (url) async => StatementFetchResult(
            bytes: _bytes('{"error":"expired"}'),
            contentType: 'application/json',
          ),
        ),
        throwsA(isA<StatementDownloadException>()),
      );
    });

    test('a non-web signed URL is refused before fetching', () async {
      var called = false;
      await expectLater(
        fetchStatement(
          signedUrl: 'file:///etc/passwd',
          period: null,
          date: null,
          fetch: (url) async {
            called = true;
            return StatementFetchResult(bytes: _pdf());
          },
        ),
        throwsA(isA<StatementDownloadException>()),
      );
      expect(called, isFalse, reason: 'a non-web link is never fetched');
      await expectLater(
        fetchStatement(
          signedUrl: 'not a url',
          period: null,
          date: null,
          fetch: (url) async => StatementFetchResult(bytes: _pdf()),
        ),
        throwsA(isA<StatementDownloadException>()),
      );
    });

    test('a statement larger than the guard is refused', () async {
      final huge = Uint8List(maxStatementBytes + 1);
      huge[0] = 0x25;
      await expectLater(
        fetchStatement(
          signedUrl: 'https://storage.example/sign',
          period: null,
          date: null,
          fetch: (url) async =>
              StatementFetchResult(bytes: huge, contentType: 'application/pdf'),
        ),
        throwsA(isA<StatementDownloadException>()),
      );
    });
  });
}
