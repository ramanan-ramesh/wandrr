import 'package:equatable/equatable.dart';
import 'package:wandrr/data/trip/models/budgeting/expense.dart';
import 'package:wandrr/data/trip/models/budgeting/expense_category.dart';
import 'package:wandrr/data/trip/models/datetime_extensions.dart';
import 'package:wandrr/data/trip/models/transit.dart';
import 'package:wandrr/data/trip/models/trip_entity_validation_result.dart';

/// Read-only representation of a multi-leg journey.
/// Created by grouping TransitFacade items by journeyId.
/// Not stored in DB - purely for UI/business logic.
class TransitJourneyFacade {
  final String journeyId;
  final String tripId;

  /// Legs sorted by departureDateTime (ascending)
  final List<TransitFacade> legs;

  TransitJourneyFacade({
    required this.journeyId,
    required this.tripId,
    required List<TransitFacade> unsortedLegs,
  }) : legs = List.from(unsortedLegs)
          ..sort((a, b) => (a.departureDateTime ?? DateTime(0))
              .compareTo(b.departureDateTime ?? DateTime(0)));

  /// Calculate layover duration between two legs
  Duration? getLayoverDuration(int fromLegIndex) {
    if (fromLegIndex < 0 || fromLegIndex >= legs.length - 1) {
      return null;
    }
    final currentArrival = legs[fromLegIndex].arrivalDateTime;
    final nextDeparture = legs[fromLegIndex + 1].departureDateTime;
    if (currentArrival == null || nextDeparture == null) {
      return null;
    }
    return nextDeparture.difference(currentArrival);
  }
}

/// Read-only aggregate view of a multi-leg journey's expense.
///
/// Used so that expense-centric views (e.g. the budgeting expense list) can
/// show a single row describing the whole journey (source to destination)
/// instead of one row per leg, regardless of whether the cost was entered
/// once for the whole journey or split across individual legs - both cases
/// are handled identically since the amounts are simply summed across legs.
///
/// Not stored in DB - purely derived from the underlying legs' own
/// [TransitFacade.expense] fields.
class TransitJourneyExpenseEntry extends Equatable
    implements ExpenseBearingTripEntity<TransitValidationError> {
  final TransitJourneyFacade journey;

  const TransitJourneyExpenseEntry(this.journey);

  String get journeyId => journey.journeyId;

  /// Legs sorted by departure time (ascending).
  List<TransitFacade> get legs => journey.legs;

  @override
  String? get id => journey.journeyId;

  @override
  ExpenseFacade get expense => _aggregateExpense(journey);

  @override
  set expense(ExpenseFacade value) {}

  @override
  String get title => _buildTitle(journey);

  @override
  set title(String value) {}

  @override
  ExpenseCategory get category =>
      TransitFacade.getExpenseCategory(journey.legs.first.transitOption);

  @override
  set category(ExpenseCategory value) {}

  /// Sums each leg's `paidBy` contributions (per contributor) and unions
  /// their `splitBy` lists. Legs whose currency does not match the first
  /// leg's currency are skipped in the sum (mixed-currency journeys are an
  /// edge case not handled here - the journey editor keeps all legs on the
  /// same currency when consolidating to a single expense).
  static ExpenseFacade _aggregateExpense(TransitJourneyFacade journey) {
    final canonicalCurrency = journey.legs.first.expense.currency;
    final paidBy = <String, double>{};
    final splitBy = <String>{};
    DateTime? earliestExpenseDate;
    var hasChargedLeg = false;
    var areAllChargedLegsPaid = true;
    for (final leg in journey.legs) {
      splitBy.addAll(leg.expense.splitBy);
      if (leg.expense.currency == canonicalCurrency) {
        leg.expense.paidBy.forEach((contributor, amount) {
          paidBy[contributor] = (paidBy[contributor] ?? 0) + amount;
        });
      }
      if (leg.expense.totalExpense.amount > 0) {
        hasChargedLeg = true;
        areAllChargedLegsPaid &= leg.expense.isPaid;
      }
      final legDate = leg.expense.dateTime;
      if (legDate != null &&
          (earliestExpenseDate == null ||
              legDate.isBefore(earliestExpenseDate))) {
        earliestExpenseDate = legDate;
      }
    }
    return ExpenseFacade(
      currency: canonicalCurrency,
      paidBy: paidBy,
      splitBy: splitBy.toList(),
      dateTime: earliestExpenseDate ?? journey.legs.first.departureDateTime,
      isPaid: hasChargedLeg && areAllChargedLegsPaid,
    );
  }

  static String _buildTitle(TransitJourneyFacade journey) {
    final first = journey.legs.first;
    final last = journey.legs.last;
    if (first.departureLocation != null &&
        last.arrivalLocation != null &&
        first.departureDateTime != null) {
      final dateTime =
          '${first.departureDateTime!.monthFormat} ${first.departureDateTime!.day}';
      return '${first.departureLocation} to ${last.arrivalLocation} on $dateTime';
    }
    return 'Unnamed Entry';
  }

  @override
  TransitJourneyExpenseEntry clone() => TransitJourneyExpenseEntry(
        TransitJourneyFacade(
          journeyId: journey.journeyId,
          tripId: journey.tripId,
          unsortedLegs: journey.legs.map((leg) => leg.clone()).toList(),
        ),
      );

  @override
  Iterable<TransitValidationError> getValidationErrors() =>
      journey.legs.expand((leg) => leg.getValidationErrors());

  @override
  List<Object?> get props => [journeyId, legs];
}
