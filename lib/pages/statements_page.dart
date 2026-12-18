// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// eBank statements page - statement list and download via Storage signed URLs.
// Statements - list and download via BFF → Storage signed URLs.
//
// APP-6: the download SAVES THE STATEMENT TO THE DEVICE. The signed URL is an
// address on the customer's network; handing it to the customer in a snackbar
// is not a download - it is a link they would have to copy somewhere else.
// The bytes are fetched here and handed to the platform seam, which writes the
// file (a Download directory on the phone, a browser download on the web).
import 'package:flutter/material.dart';
import '../theme.dart';
import '../app_context.dart';
import '../statement_download.dart';
import '../platform/platform.dart';

class StatementsPage extends StatefulWidget {
  final EBankContext appContext;
  final String? accountId;

  const StatementsPage({
    super.key,
    required this.appContext,
    this.accountId,
  });

  @override
  State<StatementsPage> createState() => _StatementsPageState();
}

class _StatementsPageState extends State<StatementsPage> {
  List<dynamic> _statements = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadStatements();
  }

  Future<void> _loadStatements() async {
    setState(() => _loading = true);
    try {
      final path = widget.accountId != null
          ? '/v1/accounts/${widget.accountId}/statements'
          : '/v1/accounts/statements';
      final response = await widget.appContext.services!.ledger.get(path);
      if (response.isSuccess && response.data != null) {
        setState(() {
          _statements = response.data!['data'] as List<dynamic>? ?? [];
          _loading = false;
        });
      } else {
        setState(() {
          _statements = [];
          _loading = false;
        });
      }
    } catch (_) {
      setState(() {
        _statements = [];
        _loading = false;
      });
    }
  }

  /// Statements currently being saved, so a second tap does not start a
  /// second download of the same object.
  final Set<String> _saving = {};

  Future<void> _downloadStatement(Map<String, dynamic> statement) async {
    final objectPath = statement['objectPath'] as String?;
    if (objectPath == null) return;
    if (_saving.contains(objectPath)) return;
    setState(() => _saving.add(objectPath));
    try {
      // Ask the storage service for the short-lived signed URL, then fetch
      // the bytes and save them. The URL itself is never shown as the result.
      final response = await widget.appContext.services!.storage.post(
        '/v1/storage/sign-read',
        body: {'objectPath': objectPath},
      );
      final signedUrl = response.isSuccess
          ? (response.data?['signedUrl'] as String?)
          : null;
      if (signedUrl == null || signedUrl.isEmpty) {
        _report('The statement is not available right now. Please try again.');
        return;
      }
      final download = await fetchStatement(
        signedUrl: signedUrl,
        period: statement['period'] as String?,
        date: statement['date'] as String?,
        fetch: fetchSignedUrl,
      );
      final saved = await saveStatementFile(
        fileName: download.fileName,
        bytes: download.bytes,
      );
      if (saved.ok) {
        _report('Saved ${download.fileName} to your device.');
      } else {
        _report(saved.error ?? 'The statement could not be saved.');
      }
    } on StatementDownloadException catch (e) {
      _report(e.message);
    } catch (_) {
      _report('The statement could not be saved. Please try again.');
    } finally {
      if (mounted) setState(() => _saving.remove(objectPath));
    }
  }

  void _report(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(
            child: CircularProgressIndicator(color: Sentin8Colors.primary)),
      );
    }

    return Scaffold(
      backgroundColor: Sentin8Colors.background,
      body: Padding(
        padding: const EdgeInsets.all(Sentin8Spacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Statements', style: Sentin8Text.headlineLarge),
            const SizedBox(height: Sentin8Spacing.lg),
            if (_statements.isEmpty)
              const GlassPanel(
                child: Center(
                  child: Column(
                    children: [
                      Icon(Icons.description_outlined,
                          size: 48, color: Sentin8Colors.textSecondary),
                      SizedBox(height: Sentin8Spacing.md),
                      Text('No statements available',
                          style: Sentin8Text.headlineMedium),
                    ],
                  ),
                ),
              )
            else
              Expanded(
                child: ListView.builder(
                  itemCount: _statements.length,
                  itemBuilder: (context, index) {
                    final statement =
                        _statements[index] as Map<String, dynamic>;
                    final period =
                        statement['period'] as String? ?? 'Statement';
                    final date = statement['date'] as String? ?? '';
                    final size = statement['sizeBytes'] as int?;

                    return Padding(
                      padding: const EdgeInsets.only(bottom: Sentin8Spacing.xs),
                      child: ListTile(
                        leading: const Icon(Icons.description,
                            color: Sentin8Colors.primary),
                        title: Text(period, style: Sentin8Text.bodyMedium),
                        subtitle: Text(
                          date +
                              (size != null ? ' · ${_formatSize(size)}' : ''),
                          style: Sentin8Text.labelSmall,
                        ),
                        trailing: _saving.contains(statement['objectPath'])
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Sentin8Colors.primary,
                                  ),
                                ),
                              )
                            : IconButton(
                                icon: const Icon(Icons.download,
                                    color: Sentin8Colors.primary),
                                onPressed: () =>
                                    _downloadStatement(statement),
                              ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
    return '${(bytes / (1024 * 1024)).round()} MB';
  }
}
