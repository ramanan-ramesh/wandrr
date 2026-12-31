import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:wandrr/blocs/trip/bloc.dart';
import 'package:wandrr/blocs/trip/events.dart';
import 'package:wandrr/blocs/trip/states.dart';
import 'package:wandrr/data/app/models/data_states.dart';
import 'package:wandrr/data/app/repository_extensions.dart';
import 'package:wandrr/data/trip/models/budgeting/expense.dart';
import 'package:wandrr/data/trip/models/budgeting/expense_category.dart';
import 'package:wandrr/data/trip/models/budgeting/expense_sort_options.dart';
import 'package:wandrr/data/trip/models/transit.dart';
import 'package:wandrr/data/trip/models/transit_journey.dart';
import 'package:wandrr/data/trip/services/transit_journey_service.dart';
import 'package:wandrr/l10n/extension.dart';
import 'package:wandrr/presentation/app/theming/app_colors.dart';
import 'package:wandrr/presentation/app/widgets/text.dart';
import 'package:wandrr/presentation/trip/bloc_extensions.dart';
import 'package:wandrr/presentation/trip/pages/trip_editor/budgeting/expenses/readonly_expense.dart';
import 'package:wandrr/presentation/trip/pages/trip_editor/trip_editor_constants.dart';
import 'package:wandrr/presentation/trip/repository_extensions.dart';
import 'package:wandrr/presentation/trip/widgets/shimmer_placeholder.dart';
import 'package:wandrr/presentation/trip/widgets/trip_entity_update_handler.dart';

import 'budget_tile.dart';

class ExpenseListView extends StatefulWidget {
  const ExpenseListView({super.key});

  @override
  State<ExpenseListView> createState() => _ExpenseListViewState();
}

class _ExpenseListViewState extends State<ExpenseListView> {
  // State
  ExpenseSortOption _selectedSortOption = ExpenseSortOption.newToOld;
  bool _costSortAscending = true;
  bool _dateSortNewestFirst = true;
  static late Map<ExpenseCategory, String> _categoryNames;
  List<ExpenseBearingTripEntity> _expenses = <ExpenseBearingTripEntity>[];
  Future<Iterable<ExpenseBearingTripEntity>>? _sortingFuture;
  int _animationToken = 0;

  // UI constants
  static const Duration _kAnimationDuration = Duration(milliseconds: 350);
  static const double _kSortRowVerticalPadding = 12.0;
  static const double _kSortRowHorizontalPadding = 16.0;
  static const double _kEmptyListHeight = 200.0;
  static const double _kListItemBorderRadius = 12.0;
  static const double _kListItemVerticalPadding = 7.0;
  static const double _kListItemHorizontalPadding = 4.0;
  static const double _kToggleMinHeight = 40.0;
  static const double _kToggleMinWidth = 48.0;
  static const double _kIconSpacing = 4.0;

  @override
  Widget build(BuildContext context) {
    _initializeCategoryNames();
    final sortDropdown = _buildSortToggleRow();
    return Column(
      key: const ValueKey('ExpenseListView_Root_Column'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            _kSortRowHorizontalPadding,
            _kSortRowVerticalPadding,
            _kSortRowHorizontalPadding,
            4,
          ),
          child: sortDropdown,
        ),
        Expanded(
          child: StreamBuilder<bool>(
            stream: context.tripRepository.activeTrip!.isFullyLoaded,
            initialData: context.tripRepository.activeTrip!.isFullyLoadedValue,
            builder: (context, snapshot) {
              final isLoaded = snapshot.data ?? false;
              return BlocConsumer<TripManagementBloc, TripManagementState>(
                buildWhen: _shouldRebuildList,
                builder: (context, state) {
                  _refreshExpenses();
                  return FutureBuilder<Iterable<ExpenseBearingTripEntity>>(
                    future: _sortingFuture,
                    builder: (context, snapshot) {
                      final isDone =
                          snapshot.connectionState == ConnectionState.done;
                      final hasData = snapshot.hasData && snapshot.data != null;
                      final child = (!isDone || !hasData)
                          ? _buildLoading()
                          : _buildExpenseList(
                              snapshot.data!.toList(), isLoaded);
                      final childKey = (!isDone || !hasData)
                          ? 'loading-$_animationToken'
                          : 'list-${_selectedSortOption.name}-$_animationToken';
                      return _animatedSwitcher(childKey, child);
                    },
                  );
                },
                listener: (context, state) {},
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSortToggleRow() {
    return Row(
      key: const ValueKey('SortControls_Row'),
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        const Expanded(
          child: BudgetTile(
            key: ValueKey('ExpenseListView_BudgetTile'),
          ),
        ),
        const SizedBox(width: 8),
        ToggleButtons(
          key: const ValueKey('ExpenseListView_Sorting_ToggleButtons'),
          isSelected: [
            _selectedSortOption == ExpenseSortOption.lowToHighCost ||
                _selectedSortOption == ExpenseSortOption.highToLowCost,
            _selectedSortOption == ExpenseSortOption.category,
            _selectedSortOption == ExpenseSortOption.oldToNew ||
                _selectedSortOption == ExpenseSortOption.newToOld,
          ],
          onPressed: _onToggleSortOption,
          constraints: const BoxConstraints(
            minHeight: _kToggleMinHeight,
            minWidth: _kToggleMinWidth,
          ),
          children: [
            Padding(
              padding: const EdgeInsets.all(3.0),
              child: Row(
                key: const ValueKey('ExpenseListView_SortByCost_Row'),
                children: [
                  const Icon(Icons.attach_money_rounded),
                  const SizedBox(width: _kIconSpacing),
                  Icon(
                    _costSortAscending
                        ? Icons.arrow_downward_rounded
                        : Icons.arrow_upward_rounded,
                  ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12.0),
              child: Icon(Icons.category_outlined),
            ),
            Padding(
              padding: const EdgeInsets.all(3.0),
              child: Row(
                key: const ValueKey('ExpenseListView_SortByDate_Row'),
                children: [
                  const Icon(Icons.calendar_today_rounded),
                  const SizedBox(width: _kIconSpacing),
                  Icon(
                    _dateSortNewestFirst
                        ? Icons.arrow_upward_rounded
                        : Icons.arrow_downward_rounded,
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _animatedSwitcher(String keyString, Widget child) {
    return AnimatedSwitcher(
      duration: _kAnimationDuration,
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (widget, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.0, 0.06),
            end: Offset.zero,
          ).animate(animation),
          child: widget,
        ),
      ),
      child: KeyedSubtree(key: ValueKey(keyString), child: child),
    );
  }

  Widget _buildLoading() {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(
        vertical: _kListItemVerticalPadding,
        horizontal: _kListItemHorizontalPadding,
      ),
      itemCount: 4,
      itemBuilder: (_, i) => Padding(
        padding: const EdgeInsets.symmetric(
          vertical: _kListItemVerticalPadding,
          horizontal: _kListItemHorizontalPadding,
        ),
        child: ShimmerPlaceholder(
          height: 70,
          borderRadius: BorderRadius.circular(_kListItemBorderRadius),
        ),
      ),
    );
  }

  Widget _buildExpenseList(
      List<ExpenseBearingTripEntity> sortedExpenses, bool isLoaded) {
    _expenses = sortedExpenses;
    if (_expenses.isEmpty && !isLoaded) {
      return ListView.builder(
        itemCount: 3,
        itemBuilder: (context, index) {
          return Padding(
            padding: const EdgeInsets.symmetric(
              vertical: _kListItemVerticalPadding,
              horizontal: _kListItemHorizontalPadding,
            ),
            child: ShimmerPlaceholder(
              height: 70,
              borderRadius: BorderRadius.circular(_kListItemBorderRadius),
            ),
          );
        },
      );
    }
    if (_expenses.isEmpty) {
      return Center(
        child: SizedBox(
          height: _kEmptyListHeight,
          child: Center(
            child: PlatformTextElements.createSubHeader(
              context: context,
              text: context.localizations.noExpensesCreated,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    final itemCount = isLoaded
        ? _expenses.length
        : (_expenses.length < 3 ? 3 : _expenses.length + 1);
    return ListView.builder(
      key: const ValueKey('ExpensesListView_ListView'),
      padding: const EdgeInsets.only(
          bottom: TripEditorPageConstants.fabContentPaddingBig),
      itemCount: itemCount,
      itemBuilder: (context, index) {
        if (!isLoaded && index >= _expenses.length) {
          return Padding(
            padding: const EdgeInsets.symmetric(
              vertical: _kListItemVerticalPadding,
              horizontal: _kListItemHorizontalPadding,
            ),
            child: ShimmerPlaceholder(
              height: 70,
              borderRadius: BorderRadius.circular(_kListItemBorderRadius),
            ),
          );
        }
        final item = _expenses[index];
        return Padding(
          padding: const EdgeInsets.symmetric(
            vertical: _kListItemVerticalPadding,
            horizontal: _kListItemHorizontalPadding,
          ),
          child: _ExpenseListItem(
            initialExpenseBearingTripEntity: item,
            categoryNames: _categoryNames,
          ),
        );
      },
    );
  }

  void _onToggleSortOption(int index) {
    ExpenseSortOption newSortOption;
    if (index == 0) {
      final costActive =
          _selectedSortOption == ExpenseSortOption.lowToHighCost ||
              _selectedSortOption == ExpenseSortOption.highToLowCost;
      if (costActive) {
        newSortOption = _selectedSortOption == ExpenseSortOption.lowToHighCost
            ? ExpenseSortOption.highToLowCost
            : ExpenseSortOption.lowToHighCost;
        _costSortAscending = !_costSortAscending;
      } else {
        newSortOption = _costSortAscending
            ? ExpenseSortOption.lowToHighCost
            : ExpenseSortOption.highToLowCost;
      }
    } else if (index == 1) {
      newSortOption = ExpenseSortOption.category;
    } else {
      final dateActive = _selectedSortOption == ExpenseSortOption.oldToNew ||
          _selectedSortOption == ExpenseSortOption.newToOld;
      if (dateActive) {
        newSortOption = _selectedSortOption == ExpenseSortOption.oldToNew
            ? ExpenseSortOption.newToOld
            : ExpenseSortOption.oldToNew;
        _dateSortNewestFirst = !_dateSortNewestFirst;
      } else {
        newSortOption = _dateSortNewestFirst
            ? ExpenseSortOption.newToOld
            : ExpenseSortOption.oldToNew;
      }
    }

    if (newSortOption != _selectedSortOption) {
      setState(() {
        _selectedSortOption = newSortOption;
        _animationToken++;
        _sortingFuture = context.budgetingService
            .sortExpenses(_expenses, _selectedSortOption);
      });
    }
  }

  bool _shouldRebuildList(
    TripManagementState previousState,
    TripManagementState currentState,
  ) {
    if (currentState.isTripEntityUpdated<ExpenseBearingTripEntity>()) {
      final updatedState = currentState as UpdatedTripEntity;
      if (updatedState.dataState == DataState.delete ||
          updatedState.dataState == DataState.create) {
        return true;
      }
    }
    return false;
  }

  void _refreshExpenses() {
    final activeTrip = context.activeTrip;
    final list = <ExpenseBearingTripEntity>[];
    list.addAll(activeTrip.expenseCollection.items);
    // Multi-leg journeys are collapsed into a single aggregate entry
    // (source to destination) instead of one row per leg.
    final journeyService =
        TransitJourneyServiceFacade(activeTrip.transitCollection);
    list.addAll(journeyService
        .groupForExpenseDisplay(activeTrip.transitCollection.items));
    list.addAll(activeTrip.lodgingCollection.items);
    list.addAll(activeTrip.itineraryCollection
        .expand((itineraryPlanData) => itineraryPlanData.planData.sights));
    _expenses = list
        .where(
          (expense) => expense.expense.totalExpense.amount > 0,
        )
        .toList();
    _animationToken++;
    _sortingFuture =
        context.budgetingService.sortExpenses(_expenses, _selectedSortOption);
  }

  void _initializeCategoryNames() {
    _categoryNames = {
      ExpenseCategory.flights: context.localizations.flights,
      ExpenseCategory.lodging: context.localizations.lodging,
      ExpenseCategory.carRental: context.localizations.carRental,
      ExpenseCategory.publicTransit: context.localizations.publicTransit,
      ExpenseCategory.food: context.localizations.food,
      ExpenseCategory.drinks: context.localizations.drinks,
      ExpenseCategory.sightseeing: context.localizations.sightseeing,
      ExpenseCategory.activities: context.localizations.activities,
      ExpenseCategory.shopping: context.localizations.shopping,
      ExpenseCategory.fuel: context.localizations.fuel,
      ExpenseCategory.groceries: context.localizations.groceries,
      ExpenseCategory.other: context.localizations.other,
      ExpenseCategory.taxi: context.localizations.taxi,
    };
  }
}

class _ExpenseListItem extends StatefulWidget {
  final ExpenseBearingTripEntity initialExpenseBearingTripEntity;
  final Map<ExpenseCategory, String> categoryNames;

  const _ExpenseListItem({
    required this.initialExpenseBearingTripEntity,
    required this.categoryNames,
  });

  @override
  State<_ExpenseListItem> createState() => _ExpenseListItemState();
}

class _ExpenseListItemState extends State<_ExpenseListItem> {
  late ExpenseBearingTripEntity _expenseBearingTripEntity;

  @override
  void initState() {
    super.initState();
    _expenseBearingTripEntity = widget.initialExpenseBearingTripEntity;
  }

  @override
  void didUpdateWidget(covariant _ExpenseListItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialExpenseBearingTripEntity !=
        widget.initialExpenseBearingTripEntity) {
      setState(() {
        _expenseBearingTripEntity = widget.initialExpenseBearingTripEntity;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLight = context.isLightTheme;
    return Material(
      color: isLight ? Colors.white : AppColors.darkSurface,
      elevation: 0,
      borderRadius:
          BorderRadius.circular(_ExpenseListViewState._kListItemBorderRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.addTripManagementEvent(
          SelectExpenseForDetails(tripEntity: _expenseBearingTripEntity),
        ),
        borderRadius:
            BorderRadius.circular(_ExpenseListViewState._kListItemBorderRadius),
        splashColor:
            Theme.of(context).colorScheme.primary.withValues(alpha: 0.10),
        highlightColor:
            Theme.of(context).colorScheme.primary.withValues(alpha: 0.05),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(
                _ExpenseListViewState._kListItemBorderRadius),
            boxShadow: [
              BoxShadow(
                color: isLight
                    ? Colors.black.withValues(alpha: 0.10)
                    : Colors.black.withValues(alpha: 0.35),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: IntrinsicHeight(
            child: TripEntityUpdateHandler<ExpenseBearingTripEntity>(
              shouldRebuild: (beforeUpdate, afterUpdate) {
                final current = _expenseBearingTripEntity;
                // Journey aggregate rows are not stored entities themselves -
                // reconcile them whenever one of their underlying legs
                // changes (matched by journeyId) instead of by id.
                if (current is TransitJourneyExpenseEntry) {
                  if (afterUpdate is! TransitFacade ||
                      afterUpdate.journeyId != current.journeyId) {
                    return false;
                  }
                  final legs = context.activeTrip.transitCollection.items
                      .where((leg) => leg.journeyId == current.journeyId)
                      .toList();
                  if (legs.length <= 1) {
                    // The journey no longer has multiple legs; the next
                    // create/delete-triggered list refresh will replace this
                    // row entirely.
                    return false;
                  }
                  _expenseBearingTripEntity = TransitJourneyExpenseEntry(
                    TransitJourneyFacade(
                      journeyId: current.journeyId,
                      tripId: current.journey.tripId,
                      unsortedLegs: legs,
                    ),
                  );
                  return true;
                }
                if (beforeUpdate.id == current.id) {
                  _expenseBearingTripEntity = afterUpdate;
                  return true;
                }
                return false;
              },
              widgetBuilder: (context) {
                return ReadonlyExpenseListItem(
                  categoryNames: widget.categoryNames,
                  expenseBearingTripEntity: _expenseBearingTripEntity,
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

const Map<ExpenseCategory, IconData> iconsForCategories = {
  ExpenseCategory.flights: Icons.flight_rounded,
  ExpenseCategory.lodging: Icons.hotel_rounded,
  ExpenseCategory.carRental: Icons.car_rental_outlined,
  ExpenseCategory.publicTransit: Icons.emoji_transportation_rounded,
  ExpenseCategory.food: Icons.fastfood_rounded,
  ExpenseCategory.drinks: Icons.local_drink_rounded,
  ExpenseCategory.sightseeing: Icons.attractions_rounded,
  ExpenseCategory.activities: Icons.confirmation_num_rounded,
  ExpenseCategory.shopping: Icons.shopping_bag_rounded,
  ExpenseCategory.fuel: Icons.local_gas_station_rounded,
  ExpenseCategory.groceries: Icons.local_grocery_store_rounded,
  ExpenseCategory.other: Icons.feed_rounded,
  ExpenseCategory.taxi: Icons.local_taxi_rounded,
};
