import 'dart:async';

import 'package:wandrr/data/store/models/model_collection.dart';
import 'package:wandrr/data/trip/models/api_service.dart';
import 'package:wandrr/data/trip/models/budgeting/expense.dart';
import 'package:wandrr/data/trip/models/budgeting/money.dart';
import 'package:wandrr/data/trip/models/transit.dart';
import 'package:wandrr/data/trip/models/transit_journey.dart';
import 'package:wandrr/data/trip/models/trip_entity_validation_result.dart';

// =============================================================================
// TRANSIT JOURNEY SERVICE CONTRACT
// =============================================================================

/// Service for managing multi-leg journeys.
/// Handles grouping, validation, querying operations, and expense calculations.
abstract class TransitJourneyServiceFacade {
  /// Get a specific journey by ID
  TransitJourneyFacade? getJourney(String journeyId);

  /// Returns all legs for a journey, or a single-element list with [fallback]
  /// if [journeyId] is null or the journey is not found.
  Iterable<TransitFacade> getJourneyLegs(
      String? journeyId, TransitFacade fallback);

  /// If the provided list of legs has only one leg remaining, removes the journey ID from it.
  /// Returns `true` if it cleaned up a lone leg, `false` otherwise.
  bool cleanupJourneyIdIfLoneLeg(List<TransitFacade> legs);

  /// Validates all legs of a journey against per-leg rules and cross-leg sequence
  /// constraints.
  ///
  /// Returns an empty list when the journey is valid.
  /// - [JourneyValidationError.legHasErrors]: at least one leg fails its own
  ///   [TransitFacade.validate()] check.
  /// - [JourneyValidationError.sequenceViolation]: a leg's departure time is
  ///   before the previous leg's arrival time.
  List<JourneyValidationError> validateJourney(List<TransitFacade> legs);

  /// Calculates total expense for given legs in the target currency.
  /// Returns a Stream that emits the converted total as each leg's expense is converted.
  Stream<double> getTotalExpenseStream({
    required List<TransitFacade> legs,
    required String targetCurrency,
  });

  /// Groups raw per-leg transits for expense-centric display (e.g. the
  /// budgeting expense list): legs with no journeyId (or whose journeyId has
  /// no sibling legs) are returned as-is, while legs sharing a journeyId are
  /// collapsed into a single [TransitJourneyExpenseEntry] describing the
  /// whole journey.
  Iterable<ExpenseBearingTripEntity> groupForExpenseDisplay(
      Iterable<TransitFacade> transits);

  /// Consolidates the combined cost of [legs] onto `legs.first` (summing each
  /// contributor's paid amount across legs that share the first leg's
  /// currency, and unioning `splitBy`), then zeroes out the remaining legs'
  /// amounts so the journey's total - summed across all legs - stays
  /// unchanged. Mutates the given facades in place. Used when the user
  /// switches a journey from per-leg to single-expense entry.
  void consolidateExpenseOntoFirstLeg(List<TransitFacade> legs);

  factory TransitJourneyServiceFacade(
    ModelCollectionFacade<TransitFacade> transits, {
    ApiService<(Money, String), double?>? currencyConverter,
  }) {
    return TransitJourneyService(transits,
        currencyConverter: currencyConverter);
  }
}

// =============================================================================
// TRANSIT JOURNEY SERVICE IMPLEMENTATION
// =============================================================================

class TransitJourneyService implements TransitJourneyServiceFacade {
  final ModelCollectionFacade<TransitFacade> _legCollection;
  final ApiService<(Money, String), double?>? _currencyConverter;

  TransitJourneyService(
    this._legCollection, {
    ApiService<(Money, String), double?>? currencyConverter,
  }) : _currencyConverter = currencyConverter;

  @override
  TransitJourneyFacade? getJourney(String journeyId) {
    final legs = _getLegsForJourney(journeyId);
    if (legs.isEmpty) {
      return null;
    }
    return TransitJourneyFacade(
      journeyId: journeyId,
      tripId: legs.first.tripId,
      unsortedLegs: legs,
    );
  }

  @override
  Iterable<TransitFacade> getJourneyLegs(
      String? journeyId, TransitFacade fallback) {
    if (journeyId == null) {
      return [fallback];
    }
    final legs = _getLegsForJourney(journeyId);
    return legs.isEmpty ? [fallback] : legs;
  }

  @override
  bool cleanupJourneyIdIfLoneLeg(List<TransitFacade> legs) {
    if (legs.length == 1) {
      legs.first.journeyId = null;
      return true;
    }
    return false;
  }

  @override
  List<JourneyValidationError> validateJourney(List<TransitFacade> legs) {
    final errors = <JourneyValidationError>{};

    // Per-leg individual validation.
    if (legs.any((leg) => leg.getValidationErrors().isNotEmpty)) {
      errors.add(JourneyValidationError.legHasErrors);
    }

    // Cross-leg sequence: sort by departure time, then check each consecutive pair.
    if (legs.length > 1) {
      final sorted = List<TransitFacade>.from(legs)
        ..sort((a, b) => (a.departureDateTime ?? DateTime(0))
            .compareTo(b.departureDateTime ?? DateTime(0)));

      for (var i = 1; i < sorted.length; i++) {
        final prevArrival = sorted[i - 1].arrivalDateTime;
        final currDeparture = sorted[i].departureDateTime;
        if (prevArrival != null &&
            currDeparture != null &&
            currDeparture.isBefore(prevArrival)) {
          errors.add(JourneyValidationError.sequenceViolation);
          break;
        }
      }
    }

    return errors.toList();
  }

  @override
  Stream<double> getTotalExpenseStream({
    required List<TransitFacade> legs,
    required String targetCurrency,
  }) async* {
    if (legs.isEmpty) {
      yield 0.0;
      return;
    }

    var runningTotal = 0.0;

    for (final leg in legs) {
      final expense = leg.expense;
      final amount = expense.totalExpense.amount;

      if (amount == 0) {
        continue;
      }

      if (expense.currency == targetCurrency) {
        runningTotal += amount;
        yield runningTotal;
      } else if (_currencyConverter != null) {
        final converted = await _currencyConverter!.queryData(
          (Money(amount: amount, currency: expense.currency), targetCurrency),
        );
        if (converted != null) {
          runningTotal += converted;
          yield runningTotal;
        }
      }
    }
  }

  List<TransitFacade> _getLegsForJourney(String journeyId) =>
      _legCollection.items.where((leg) => leg.journeyId == journeyId).toList();

  @override
  Iterable<ExpenseBearingTripEntity> groupForExpenseDisplay(
      Iterable<TransitFacade> transits) {
    final transitList = transits.toList();
    final result = <ExpenseBearingTripEntity>[];
    final handledJourneyIds = <String>{};

    for (final transit in transitList) {
      final journeyId = transit.journeyId;
      if (journeyId == null) {
        result.add(transit);
        continue;
      }
      if (!handledJourneyIds.add(journeyId)) {
        // This journey's aggregate entry was already added.
        continue;
      }

      final legs =
          transitList.where((leg) => leg.journeyId == journeyId).toList();
      if (legs.length <= 1) {
        // Orphaned journeyId with no sibling legs - treat as standalone.
        result.add(transit);
        continue;
      }
      result.add(TransitJourneyExpenseEntry(TransitJourneyFacade(
        journeyId: journeyId,
        tripId: transit.tripId,
        unsortedLegs: legs,
      )));
    }

    return result;
  }

  @override
  void consolidateExpenseOntoFirstLeg(List<TransitFacade> legs) {
    if (legs.length < 2) {
      return;
    }
    final canonical = legs.first;
    final canonicalCurrency = canonical.expense.currency;
    final mergedPaidBy = <String, double>{};
    final mergedSplitBy = <String>{};
    final chargedLegs =
        legs.where((leg) => leg.expense.totalExpense.amount > 0).toList();
    final isMergedExpensePaid = chargedLegs.isEmpty
        ? canonical.expense.isPaid
        : chargedLegs.every((leg) => leg.expense.isPaid);

    for (final leg in legs) {
      mergedSplitBy.addAll(leg.expense.splitBy);
      mergedSplitBy.addAll(leg.expense.paidBy.keys);
      if (leg.expense.currency == canonicalCurrency) {
        leg.expense.paidBy.forEach((contributor, amount) {
          mergedPaidBy[contributor] = (mergedPaidBy[contributor] ?? 0) + amount;
        });
      }
    }
    // Ensure every contributor has an entry (defaulting to 0) so the combined
    // editor shows all tripmates, not just those who already had an amount.
    for (final contributor in mergedSplitBy) {
      mergedPaidBy.putIfAbsent(contributor, () => 0);
    }

    canonical.expense.paidBy = mergedPaidBy;
    canonical.expense.splitBy = mergedSplitBy.toList();
    canonical.expense.isPaid = isMergedExpensePaid;

    for (final leg in legs.skip(1)) {
      leg.expense.currency = canonicalCurrency;
      leg.expense.isPaid = canonical.expense.isPaid;
      leg.expense.splitBy = mergedSplitBy.toList();
      leg.expense.paidBy = {for (final c in mergedSplitBy) c: 0.0};
    }
  }
}
