// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// Statement download and save (APP-6).
//
// A statement is fetched from a short-lived signed URL and SAVED TO THE
// DEVICE, not shown as a URL in a snackbar. On the browser that means a
// download; on the phone it means the bytes leave memory for a file the
// customer can open in whatever viewer the OS offers.
//
// This file is the pure part: the filename, the content type, the size guard
// and the byte transfer. The platform seam decides where the bytes land
// (`platform.saveStatementFile`), so the browser and the phone share one
// implementation of "what a downloaded statement is".

import 'dart:typed_data';

/// Statements are PDFs unless the storage object carries another type.
const String defaultStatementContentType = 'application/pdf';

/// The largest statement the app will buffer in memory.
///
/// A statement is a PDF of at most a few hundred pages; anything larger is a
/// mistake or a hostile signed URL, and streaming it into RAM on a phone is
/// how an app gets killed by the OS. The refusal is explicit rather than a
/// silent truncation.
const int maxStatementBytes = 32 * 1024 * 1024;

/// A statement ready to be saved.
class StatementDownload {
  /// The filename the OS file picker starts with.
  final String fileName;

  /// The MIME type, from the signed response when it carries one.
  final String contentType;

  /// The statement bytes.
  final Uint8List bytes;

  const StatementDownload({
    required this.fileName,
    required this.contentType,
    required this.bytes,
  });

  /// The size in bytes.
  int get sizeBytes => bytes.length;
}

/// Raised when a statement cannot be downloaded. The message is user-safe.
class StatementDownloadException implements Exception {
  const StatementDownloadException(this.message);
  final String message;

  @override
  String toString() => 'StatementDownloadException: $message';
}

/// Whether an HTTP response is a statement payload rather than an error or an
/// empty object.
///
/// A JSON error body is short and starts with `{`; a PDF starts with `%PDF`.
/// A statement with no content type is accepted only when it does not look
/// like JSON, because a JSON envelope is never a statement.
bool looksLikeStatement(Uint8List bytes, String? contentType) {
  if (bytes.isEmpty) return false;
  final ct = (contentType ?? '').toLowerCase();
  if (ct.contains('json')) return false;
  if (ct.contains('pdf')) return true;
  // No useful content type: sniff. A PDF magic number is decisive; otherwise
  // refuse anything that looks like a JSON envelope.
  if (bytes.length >= 4 &&
      bytes[0] == 0x25 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x44 &&
      bytes[3] == 0x46) {
    return true;
  }
  return bytes[0] != 0x7B; // '{'
}

/// A filename that is safe on a phone filesystem.
///
/// The statement's period and date arrive from the server, so they are data:
/// path separators, control characters and trailing dots are stripped rather
/// than trusted. The extension follows the content type so the OS opens the
/// file in the right viewer.
String statementFileName({
  String? period,
  String? date,
  String contentType = defaultStatementContentType,
}) {
  final parts = <String>[
    if (period != null && _clean(period).isNotEmpty) _clean(period),
    if (date != null && _clean(date).isNotEmpty) _clean(date),
  ];
  final stem = parts.isEmpty ? 'statement' : parts.join('-');
  final extension = contentType.toLowerCase().contains('pdf')
      ? '.pdf'
      : (contentType.toLowerCase().contains('csv') ? '.csv' : '.bin');
  return '$stem$extension';
}

String _clean(String value) => value
    // Path separators and the Windows-style reserved characters.
    .replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ')
    // Control characters.
    .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '')
    // Collapse whitespace and trim trailing dots/spaces (invalid on Windows).
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim()
    .replaceAll(RegExp(r'[. ]+$'), '')
    .replaceAll(' ', '-');

/// Download the statement behind [signedUrl] and return it ready to save.
///
/// [fetch] is the transport (the platform seam's implementation, or a test
/// double); it returns the body bytes and the response content type, or null
/// when the request failed. The signed URL is short-lived, so a failed read is
/// reported rather than silently retried forever.
Future<StatementDownload> fetchStatement({
  required String signedUrl,
  required String? period,
  required String? date,
  required Future<StatementFetchResult?> Function(String url) fetch,
}) async {
  final decision = _statementUri(signedUrl);
  if (decision != null) {
    throw StatementDownloadException(decision);
  }
  final result = await fetch(signedUrl);
  if (result == null) {
    throw const StatementDownloadException(
      'The statement download failed. Please try again.',
    );
  }
  if (result.bytes.length > maxStatementBytes) {
    throw const StatementDownloadException(
      'This statement is too large to save on this device.',
    );
  }
  if (!looksLikeStatement(result.bytes, result.contentType)) {
    throw const StatementDownloadException(
      'The download did not return a statement.',
    );
  }
  final contentType = (result.contentType ?? '').trim().isEmpty
      ? defaultStatementContentType
      : result.contentType!.split(';').first.trim();
  return StatementDownload(
    fileName: statementFileName(
      period: period,
      date: date,
      contentType: contentType,
    ),
    contentType: contentType,
    bytes: result.bytes,
  );
}

String? _statementUri(String signedUrl) {
  final uri = Uri.tryParse(signedUrl.trim());
  if (uri == null || !uri.hasScheme) {
    return 'The statement link is not a valid address.';
  }
  if (uri.scheme.toLowerCase() != 'https' && uri.scheme.toLowerCase() != 'http') {
    return 'The statement link is not a web address.';
  }
  if (uri.host.isEmpty) return 'The statement link has no host.';
  return null;
}

/// The body bytes and content type of a successful statement fetch.
class StatementFetchResult {
  final Uint8List bytes;
  final String? contentType;

  const StatementFetchResult({required this.bytes, this.contentType});
}

/// Where a saved statement landed, or why it did not.
class StatementSaveResult {
  /// True when the bytes left memory for a file (or a browser download).
  final bool ok;

  /// The path or reference shown to the customer on success.
  final String location;

  /// The user-safe reason on failure.
  final String? error;

  const StatementSaveResult._(this.ok, this.location, this.error);

  const StatementSaveResult.saved(String location)
      : this._(true, location, null);

  const StatementSaveResult.failed(String reason) : this._(false, '', reason);
}
