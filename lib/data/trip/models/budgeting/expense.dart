import 'package:equatable/equatable.dart';
import 'package:wandrr/data/trip/models/budgeting/expense_category.dart';
import 'package:wandrr/data/trip/models/budgeting/money.dart';
import 'package:wandrr/data/trip/models/trip_entity.dart';
import 'package:wandrr/data/trip/models/trip_entity_validation_result.dart';

/// Data holder for expense details.
class ExpenseFacade extends Equatable {
  String? description;
  String currency;

  Money get totalExpense {
    double total = 0;
    paidBy.forEach((key, value) {
      total += value;
    });
    return Money(amount: total, currency: currency);
  }

  Map<String, double> paidBy;
  List<String> splitBy;
  DateTime? dateTime;
  bool isPaid;

  ExpenseFacade(
      {required this.currency,
      required this.paidBy,
      required this.splitBy,
      this.description,
      this.dateTime,
      this.isPaid = false});

  ExpenseFacade.newUiEntry(
      {required Iterable<String> allTripContributors,
      required String defaultCurrency,
      ExpenseCategory? category})
      : currency = defaultCurrency,
        paidBy = Map.fromIterables(
            allTripContributors, List.filled(allTripContributors.length, 0)),
        splitBy = allTripContributors.toList(),
        isPaid = false;

  ExpenseFacade clone() => ExpenseFacade(
      description: description,
      currency: currency,
      paidBy: Map.from(paidBy),
      splitBy: List.from(splitBy),
      dateTime: dateTime?.copyWith(),
      isPaid: isPaid);

  void copyWith(ExpenseFacade expenseModelFacade) {
    description = expenseModelFacade.description;
    currency = expenseModelFacade.currency;
    paidBy = Map.from(expenseModelFacade.paidBy);
    splitBy = List.from(expenseModelFacade.splitBy);
    isPaid = expenseModelFacade.isPaid;
    dateTime = expenseModelFacade.dateTime == null
        ? null
        : DateTime(
            expenseModelFacade.dateTime!.year,
            expenseModelFacade.dateTime!.month,
            expenseModelFacade.dateTime!.day);
  }

  bool get isValid => paidBy.isNotEmpty && splitBy.isNotEmpty;

  @override
  List<Object?> get props =>
      [description, currency, paidBy, splitBy, dateTime, isPaid];
}

/// Interface for trip entities that carry an attached expense (facade).
/// Interface for trip entities that carry an attached expense (facade).
abstract class ExpenseBearingTripEntity<V extends Enum>
    implements TripEntity<V> {
  /// The facade data for the expense attached to this trip entity
  ExpenseFacade expense;

  String title;

  ExpenseCategory category;

  ExpenseBearingTripEntity(
      {required this.expense,
      this.category = ExpenseCategory.other,
      this.title = ''});
}

class StandaloneExpense extends Equatable
    implements ExpenseBearingTripEntity<ExpenseValidationError> {
  String tripId;

  @override
  ExpenseFacade expense;

  @override
  String? id;

  @override
  String title;

  @override
  ExpenseCategory category;

  StandaloneExpense(
      {required this.tripId,
      required this.expense,
      this.category = ExpenseCategory.other,
      this.id,
      this.title = ''});

  @override
  StandaloneExpense clone() {
    return StandaloneExpense(
        tripId: tripId,
        title: title,
        category: category,
        expense: expense.clone(),
        id: id);
  }

  @override
  List<Object?> get props => [tripId, expense, id, title, category];

  @override
  Iterable<ExpenseValidationError> getValidationErrors() {
    final errors = <ExpenseValidationError>[];
    if (expense.totalExpense.amount <= 0) {
      errors.add(ExpenseValidationError.invalidAmount);
    }
    if (expense.currency.isEmpty) {
      errors.add(ExpenseValidationError.invalidCurrency);
    }
    if (expense.paidBy.isEmpty || expense.splitBy.isEmpty) {
      errors.add(ExpenseValidationError.invalidSplit);
    }
    return errors;
  }
}
