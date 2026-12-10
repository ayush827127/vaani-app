import 'package:flutter/material.dart';

import '../../../l10n/l10n_extensions.dart';
import '../../../shared/models/invoice.dart';
import '../../../shared/widgets/status_chip.dart';

class BillStatusChip extends StatelessWidget {
  final Invoice invoice;

  const BillStatusChip({super.key, required this.invoice});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (label, tone) = switch (invoice.returnState) {
      'returned' => (l10n.billFullReturn, StatusTone.warning),
      'partial' => (l10n.billPartialReturn, StatusTone.warning),
      _ when invoice.status == 'cancelled' => (
          l10n.statusCancelled,
          StatusTone.danger
        ),
      _ when invoice.pendingAmount > 0.005 => (
          l10n.statusDue,
          StatusTone.warning
        ),
      _ => (l10n.statusPaid, StatusTone.success),
    };
    return StatusChip(label: label, tone: tone);
  }
}
