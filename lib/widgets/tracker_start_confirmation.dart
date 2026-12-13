import 'package:flutter/material.dart';

bool _startPending = false;

/// Keeps the confirmation and the resulting submission under the same guard.
Future<void> confirmTrackerBeforeStart(
  BuildContext context, {
  required Future<void> Function() start,
  bool isReturn = false,
}) async {
  if (_startPending) return;
  _startPending = true;
  try {
    var checked = false;
    var closing = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          void close(bool confirmed) {
            if (closing) return;
            closing = true;
            Navigator.pop(dialogContext, confirmed);
          }

          return AlertDialog(
            scrollable: true,
            constraints: const BoxConstraints(maxWidth: 420),
            title: Text(isReturn ? 'Start Return Trip' : 'Start Trip'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Before departing, make sure the GPS tracker in your assigned '
                  'vehicle is powered on and ready.',
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text(
                    'I checked that the tracker is powered on and ready.',
                  ),
                  value: checked,
                  onChanged: (value) => setState(() => checked = value == true),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => close(false),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                onPressed: checked ? () => close(true) : null,
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Confirm & Start Trip'),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed == true && context.mounted) await start();
  } finally {
    _startPending = false;
  }
}
