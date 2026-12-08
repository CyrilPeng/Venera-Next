import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('comic archive user-facing strings are translated', () {
    final translations = Map<String, dynamic>.from(
      jsonDecode(File('assets/translation.json').readAsStringSync()),
    );
    const keys = [
      'Comic Archive',
      'Updating archive list',
      'Selected archive files changed. Please select them again.',
      'Refresh failed. Showing the last loaded archive list.',
      'Archive list changed. Please refresh.',
      'WebDAV archive configuration changed. Please refresh.',
      'Not started',
      'In progress',
      'Failed',
      'Skipped (not verified)',
      'Retry this item',
      'Retry all failed items',
      'Continue unstarted items',
      'Results and retries are available until this dialog is closed. No background or restart queue.',
      'Cancellation requested. Waiting for the current operation to finish safely.',
      'Remote name already exists. Contents were not verified or overwritten.',
      'Remote archive conflicts with this transfer. No file was overwritten.',
      'Import may already be saved. Check the local library before retrying; automatic retry is disabled.',
      'Comic Archive Backup',
      'Archive to WebDAV',
      'Backup Complete',
      'No archive files',
      'Download and Import',
      'Delete selected archive files?',
      'This is only used for CBZ archive backup and restore.',
      '@a archives · @b',
      'Latest',
      'Success: @a',
      'Skipped: @a',
      'Failed: @a',
      'Success: @a, Failed: @b',
      'Deleted: @a, Failed: @b',
      'Sync archive config',
      'Sync archive WebDAV URL, username, password and remote path with app data.',
    ];

    for (final locale in translations.keys) {
      final map = Map<String, dynamic>.from(translations[locale] as Map);
      for (final key in keys) {
        expect(map, contains(key), reason: '$locale missing "$key"');
      }
    }
  });
}
