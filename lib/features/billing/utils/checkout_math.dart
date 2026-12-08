import 'dart:math';

import '../../../core/utils/constants.dart';
import '../../../core/utils/money.dart';

/// The payment-sheet arithmetic, in integer paise, as a pure value object so
/// it can be tested without a widget (PaymentBottomSheet delegates to it).
/// Paying the displayed amount always leaves exactly zero pending, so a fully
/// paid bill can never show a phantom due or a false "partial" status.
class CheckoutMath {
  final int grandP;
  final int availableAdvanceP;
  final int previousDueP;
  final bool applyAdvance;
  final bool isWalkIn;
  // Physical money handed over now; null = "not typed yet" => full payable.
  final int? typedReceivedP;

  CheckoutMath({
    required double grandTotal,
    double customerAdvance = 0,
    double customerOutstanding = 0,
    this.applyAdvance = true,
    this.isWalkIn = false,
    double? receivedTyped,
  })  : grandP = Money.toPaise(grandTotal),
        availableAdvanceP = isWalkIn ? 0 : max(0, Money.toPaise(customerAdvance)),
        previousDueP = isWalkIn ? 0 : max(0, Money.toPaise(customerOutstanding)),
        typedReceivedP = receivedTyped == null ? null : max(0, Money.toPaise(receivedTyped));

  int get advanceAppliedP =>
      (!isWalkIn && applyAdvance) ? min(availableAdvanceP, grandP) : 0;
  int get netBillDueP => grandP - advanceAppliedP;
  int get totalPayableP => netBillDueP + previousDueP;
  int get receivedP => isWalkIn ? grandP : (typedReceivedP ?? totalPayableP);
  int get pendingP => max(0, netBillDueP - receivedP);
  int get excessP => max(0, receivedP - netBillDueP);
  int get outstandingReducedP => min(excessP, previousDueP);
  int get newAdvanceFromOverpaymentP => excessP - outstandingReducedP;
  int get billCoveredP => min(receivedP, netBillDueP);
  int get invoiceReceivedP => advanceAppliedP + billCoveredP;
  int get newOutstandingP =>
      isWalkIn ? 0 : max(0, previousDueP - outstandingReducedP + pendingP);
  int get newAdvanceP =>
      isWalkIn ? 0 : max(0, availableAdvanceP - advanceAppliedP + newAdvanceFromOverpaymentP);

  String get status {
    if (pendingP == 0) return AppConstants.statusPaid;
    if (advanceAppliedP + receivedP > 0) return AppConstants.statusPartialPaid;
    return AppConstants.statusPending;
  }

  double get pending => Money.fromPaise(pendingP);
  double get invoiceReceived => Money.fromPaise(invoiceReceivedP);
  double get billCovered => Money.fromPaise(billCoveredP);
  double get advanceApplied => Money.fromPaise(advanceAppliedP);
  double get outstandingReduced => Money.fromPaise(outstandingReducedP);
  double get newOutstanding => Money.fromPaise(newOutstandingP);
  double get newAdvance => Money.fromPaise(newAdvanceP);
  double get totalPayable => Money.fromPaise(totalPayableP);
}
