import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:wandrr/blocs/trip/events.dart';
import 'package:wandrr/blocs/trip_entity_editor/events.dart';
import 'package:wandrr/data/trip/models/budgeting/money.dart';
import 'package:wandrr/data/trip/models/location/location.dart';
import 'package:wandrr/data/trip/models/location/location_timezone_date_time.dart';
import 'package:wandrr/data/trip/models/transit.dart';
import 'package:wandrr/data/trip/models/transit_journey.dart';
import 'package:wandrr/data/trip/services/transit_journey_service.dart';
import 'package:wandrr/l10n/extension.dart';
import 'package:wandrr/presentation/app/theming/app_colors.dart';
import 'package:wandrr/presentation/trip/bloc_extensions.dart';
import 'package:wandrr/presentation/trip/pages/trip_editor/editor_theme.dart';
import 'package:wandrr/presentation/trip/pages/trip_editor/transit/travel_editor.dart';
import 'package:wandrr/presentation/trip/repository_extensions.dart';
import 'package:wandrr/presentation/trip/widgets/expense_editing/expenditure_edit_tile.dart';

/// How the cost of a multi-leg journey is entered.
enum JourneyExpenseEntryMode {
  /// A single combined cost is entered once, on the first (canonical) leg;
  /// all other legs' amounts are kept at zero so the journey's total (summed
  /// across legs) stays correct.
  singleExpense,

  /// Each leg's cost is entered and edited independently.
  perLeg,
}

/// Editor for multi-leg transit journeys
/// Shows collapsible sections for each leg with journey overview
class JourneyEditor extends StatefulWidget {
  /// The initial leg being edited (used to find the journey)
  final TransitFacade initialLeg;

  /// Called when any leg in the journey is updated
  final VoidCallback onJourneyUpdated;

  const JourneyEditor({
    required this.initialLeg,
    required this.onJourneyUpdated,
    super.key,
  });

  @override
  State<JourneyEditor> createState() => JourneyEditorState();
}

class JourneyEditorState extends State<JourneyEditor> {
  late List<TransitFacade> _legs;
  late List<bool> _expandedStates;
  String? _journeyId;
  bool _isInitialized = false;

  /// Legs removed by the user that have a persisted ID and must be deleted
  /// from the repository when the FAB (save) is tapped.
  final List<TransitFacade> _removedLegs = [];

  /// Get all legs in this journey (for saving)
  List<TransitFacade> get legs => List.unmodifiable(_legs);

  JourneyExpenseEntryMode _expenseEntryMode = JourneyExpenseEntryMode.perLeg;

  /// Bumped whenever any leg's expense data changes, so the footer total can
  /// refresh without requiring the whole editor (and its text fields) to
  /// rebuild.
  final ValueNotifier<int> _expenseVersion = ValueNotifier<int>(0);

  /// Whether this is a new journey (no existing legs in DB)
  bool get isNewJourney =>
      _legs.isEmpty || _legs.every((l) => l.id == null || l.id!.isEmpty);

  TransitJourneyServiceFacade get _journeyService =>
      TransitJourneyServiceFacade(context.activeTrip.transitCollection);

  @override
  void initState() {
    super.initState();
    _initializeLegs();
  }

  @override
  void didUpdateWidget(covariant JourneyEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialLeg.journeyId != widget.initialLeg.journeyId) {
      _initializeLegs();
      setState(() {});
    }
  }

  @override
  void dispose() {
    _expenseVersion.dispose();
    super.dispose();
  }

  /// Save all legs of the journey to the database.

  ///
  /// Also flushes legs that were removed via [_removeLeg] since they are
  /// deferred until the user confirms with the FAB, not deleted immediately.
  ///
  /// Returns the number of BLoC events that will
  /// produce a `UpdatedTripEntity<TransitFacade>` state, which
  /// `ConflictAwareActionPage` uses as `_pendingOperations` to know when to pop.
  ///
  /// **Counting rules** (see `FirestoreModelCollection` class-level doc):
  ///
  /// - DELETE  → always 1 event per removed leg (Firestore always echoes
  ///   `removed`). Count unconditionally.
  ///
  /// - CREATE  → 1 event only when `leg.id == null`.
  ///   `TripEntityUpdateHandler._handleCreate` skips legs whose id is a
  ///   non-null empty string, so those produce no event.
  ///
  /// - UPDATE  → 1 event only when the leg differs from the version already
  ///   in `transitCollection`.  Firestore does **not** send a `modified` echo
  ///   for no-op writes (identical data), so counting an identical update would
  ///   stall `_pendingOperations` at 1 and prevent the page from popping.
  ///   Note: `_remainingLegJourneyIdUpdate` (the lone leg whose `journeyId` was
  ///   cleared in-memory) is already present in [_legs] and is handled here via
  ///   the same comparison — no separate step needed.
  int saveAllLegs(BuildContext context) {
    var operationCount = 0;
    final collection = context.activeTrip.transitCollection;

    // 1. Delete legs removed during this editing session.
    for (final leg in _removedLegs) {
      context.addTripManagementEvent(
        UpdateTripEntity<TransitFacade>.delete(tripEntity: leg),
      );
      operationCount++;
    }
    _removedLegs.clear();

    // 2. Create / update the remaining active legs.
    for (final leg in _legs) {
      final isNew = leg.id == null || leg.id!.isEmpty;
      if (isNew) {
        context.addTripManagementEvent(
            UpdateTripEntity<TransitFacade>.create(tripEntity: leg));
        // _handleCreate skips non-null ids (including ""); only null → tryAdd
        // → Firestore echo → event.
        if (leg.id == null) {
          operationCount++;
        }
      } else {
        // Only dispatch when the leg has actually changed vs what is stored.
        // Firestore does not send a `modified` event for identical writes, so
        // counting a no-op update would leave _pendingOperations stuck at > 0.
        final stored =
            collection.items.where((t) => t.id == leg.id).firstOrNull;
        if (stored == null || stored != leg) {
          context.addTripManagementEvent(
              UpdateTripEntity<TransitFacade>.update(tripEntity: leg));
          operationCount++;
        }
      }
    }

    return operationCount;
  }

  /// IDs of legs staged for deletion — passed to the conflict scanner so that
  /// removed legs are not reported as conflicts against remaining legs.
  Set<String> _removedLegIds() => _removedLegs
      .where((l) => l.id != null && l.id!.isNotEmpty)
      .map((l) => l.id!)
      .toSet();

  void _initializeLegs() {
    _journeyId = widget.initialLeg.journeyId;

    // Reset any deferred removal state from a previous editing session.
    _removedLegs.clear();

    // Use service to load legs – returns all journey legs or a single-element
    // list when there's no journey.
    _legs =
        _journeyService.getJourneyLegs(_journeyId, widget.initialLeg).toList();

    _sortLegs();
    // Find the index of the clicked leg after sorting
    final indexOfInitialTransit =
        _legs.indexWhere((leg) => leg.id == widget.initialLeg.id);
    final expandedLegIndex =
        indexOfInitialTransit >= 0 ? indexOfInitialTransit : 0;
    _expandedStates = List.generate(_legs.length, (i) => i == expandedLegIndex);
    _expenseEntryMode = _inferExpenseEntryMode(_legs);
    _isInitialized = true;
  }

  /// Infers the journey's expense display mode from the persisted
  /// [TransitFacade.journeyExpenseEntryMode] field, which is written onto
  /// every leg whenever the toggle is changed (see
  /// [_onExpenseEntryModeChanged]) so it survives reopening the editor
  /// later. Falls back to [JourneyExpenseEntryMode.perLeg] — the default —
  /// when no leg has an explicit mode stored yet (e.g. brand-new journeys,
  /// or journeys created before this field existed).
  JourneyExpenseEntryMode _inferExpenseEntryMode(List<TransitFacade> legs) {
    if (legs.length < 2) {
      return JourneyExpenseEntryMode.perLeg;
    }
    final storedValue = legs
        .map((leg) => leg.journeyExpenseEntryMode)
        .firstWhere((value) => value != null, orElse: () => null);
    return _modeFromStoredValue(storedValue);
  }

  JourneyExpenseEntryMode _modeFromStoredValue(String? value) {
    return value == _singleExpenseModeValue
        ? JourneyExpenseEntryMode.singleExpense
        : JourneyExpenseEntryMode.perLeg;
  }

  static const _singleExpenseModeValue = 'single';
  static const _perLegModeValue = 'perLeg';

  static String _modeToStoredValue(JourneyExpenseEntryMode mode) =>
      mode == JourneyExpenseEntryMode.singleExpense
          ? _singleExpenseModeValue
          : _perLegModeValue;

  /// Stamps the current [_expenseEntryMode] onto every leg so it is
  /// persisted (redundantly, like `journeyId`) and remembered the next time
  /// this journey is opened, regardless of which leg is loaded first.
  void _persistExpenseEntryModeOnAllLegs() {
    final value = _modeToStoredValue(_expenseEntryMode);
    for (final leg in _legs) {
      leg.journeyExpenseEntryMode = value;
    }
  }

  void _onExpenseEntryModeChanged(JourneyExpenseEntryMode newMode) {
    if (newMode == _expenseEntryMode) {
      return;
    }
    setState(() {
      if (newMode == JourneyExpenseEntryMode.singleExpense) {
        _journeyService.consolidateExpenseOntoFirstLeg(_legs);
      }
      _expenseEntryMode = newMode;
      _persistExpenseEntryModeOnAllLegs();
    });
    _expenseVersion.value++;
    widget.onJourneyUpdated();
  }

  void _toggleLegExpansion(int index) {
    setState(() {
      _expandedStates[index] = !_expandedStates[index];
    });
  }

  /// Sorts [_legs] in-place by departure date/time (nulls last).
  void _sortLegs() {
    _legs.sort((a, b) {
      if (a.departureDateTime == null && b.departureDateTime == null) {
        return 0;
      }
      if (a.departureDateTime == null) {
        return 1;
      }
      if (b.departureDateTime == null) {
        return -1;
      }
      return a.departureDateTime!.compareTo(b.departureDateTime!);
    });
  }

  void _addNewLeg() {
    final tripData = context.activeTrip;
    final contributors = tripData.tripMetadata.contributors;
    final isConvertingFromStandalone = _journeyId == null;

    // Generate journeyId if this is converting from standalone
    if (isConvertingFromStandalone) {
      _journeyId = DateTime.now().millisecondsSinceEpoch.toString();
      // Update existing leg with journeyId
      _legs.first.journeyId = _journeyId;
    }

    // Create new leg with same journeyId
    final newLeg = TransitFacade.newUiEntry(
      tripId: tripData.tripMetadata.id!,
      transitOption: _legs.last.transitOption,
      allTripContributors: contributors,
      defaultCurrency: tripData.tripMetadata.budget.currency,
      journeyId: _journeyId,
      journeyExpenseEntryMode: _modeToStoredValue(_expenseEntryMode),
    );

    // Pre-fill departure from last leg's arrival
    newLeg.departureLocation = _legs.last.arrivalLocation?.clone();

    setState(() {
      _legs.add(newLeg);
      _expandedStates.add(true); // Expand new leg
      // Collapse other legs
      for (var i = 0; i < _expandedStates.length - 1; i++) {
        _expandedStates[i] = false;
      }
      // New leg has no departure time yet so sort won't change order,
      // but call it for consistency.
      _sortLegs();
      if (isConvertingFromStandalone) {
        // First time this becomes a journey. Default to per-leg entry
        // (the standard default) unless the single leg already had an
        // explicitly stored mode.
        _expenseEntryMode =
            _modeFromStoredValue(_legs.first.journeyExpenseEntryMode);
        _persistExpenseEntryModeOnAllLegs();
        if (_expenseEntryMode == JourneyExpenseEntryMode.singleExpense) {
          _journeyService.consolidateExpenseOntoFirstLeg(_legs);
        }
      }
    });

    widget.onJourneyUpdated();
  }

  void _removeLeg(int index) {
    if (_legs.length <= 1) {
      return; // Can't remove the last leg
    }

    final legToRemove = _legs[index];
    final isRemovingCanonicalExpense =
        _expenseEntryMode == JourneyExpenseEntryMode.singleExpense &&
            index == 0;

    setState(() {
      _legs.removeAt(index);
      _expandedStates.removeAt(index);

      if (isRemovingCanonicalExpense && _legs.isNotEmpty) {
        // The removed leg held the whole journey's combined cost - migrate
        // it onto the new first leg so the total isn't lost.
        _legs.first.expense.copyWith(legToRemove.expense);
      }

      // If only one leg remains, it becomes a standalone transit (no journeyId).
      if (_journeyService.cleanupJourneyIdIfLoneLeg(_legs)) {
        _journeyId = null;

        // If the remaining leg is already persisted we must strip its journeyId
        // in the repository too — handled via the change-comparison in saveAllLegs
        // (the leg's journeyId is already null in-memory so stored != leg).
      }
    });

    // Stage the removed leg for deletion when the user confirms with the FAB.
    // Only legs that already exist in the repository need a delete event.
    if (legToRemove.id != null && legToRemove.id!.isNotEmpty) {
      _removedLegs.add(legToRemove);
    }

    // Notify the TripEntityEditorBloc about the new journey shape so that
    // conflict detection re-runs with the updated leg list.
    // Pass removed leg IDs so the scanner excludes them — they are still in
    // the Firestore collection but logically gone from this editing session.
    context.addTripEntityEditorEvent<TransitFacade>(
        UpdateJourney(_legs, removedLegIds: _removedLegIds()));

    _expenseVersion.value++;
    widget.onJourneyUpdated();
  }

  void _onLegUpdated(int index, {bool needsRebuild = true}) {
    // Only call setState if the change requires a visual rebuild (e.g., location/time changes).
    // Expense changes don't need rebuilds and calling setState disrupts text field editing.
    if (needsRebuild) {
      setState(_sortLegs);
      // Time or location might have changed, trigger conflict scan
      context.addTripEntityEditorEvent<TransitFacade>(
          UpdateJourney(_legs, removedLegIds: _removedLegIds()));
    } else {
      // Expense edits don't need a full rebuild, but the footer total still
      // needs to reflect the change.
      _expenseVersion.value++;
    }
    widget.onJourneyUpdated();
  }

  /// Handles edits made through the combined (single-expense) editor, which
  /// always writes onto the canonical (first) leg's expense.
  void _handleCombinedExpenseUpdated(
      Map<String, double> paidBy, List<String> splitBy, Money totalExpense,
      {required bool isPaid}) {
    final canonical = _legs.first;
    canonical.expense.paidBy = Map.from(paidBy);
    canonical.expense.splitBy = List.from(splitBy);
    canonical.expense.currency = totalExpense.currency;
    canonical.expense.isPaid = isPaid;
    _onLegUpdated(0, needsRebuild: false);
  }

  /// Deletes all legs of the current journey.  /// Returns the number of dispatched delete operations.

  int deleteEntireJourney(BuildContext context) {
    var operationCount = 0;
    for (final leg in _legs) {
      if (leg.id != null && leg.id!.isNotEmpty) {
        context.addTripManagementEvent(
          UpdateTripEntity<TransitFacade>.delete(tripEntity: leg),
        );
        operationCount++;
      }
    }
    // Also delete any legs that were previously removed from the editor.
    for (final leg in _removedLegs) {
      context.addTripManagementEvent(
        UpdateTripEntity<TransitFacade>.delete(tripEntity: leg),
      );
      operationCount++;
    }
    _removedLegs.clear();
    return operationCount;
  }

  TransitJourneyFacade? _getJourneyFacade() {
    if (_journeyId == null || _legs.length < 2) {
      return null;
    }
    return TransitJourneyFacade(
      journeyId: _journeyId!,
      tripId: _legs.first.tripId,
      unsortedLegs: _legs,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_isInitialized) {
      return const Center(child: CircularProgressIndicator());
    }

    final journey = _getJourneyFacade();
    final hasMultipleLegs = _legs.length > 1;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Journey route header with expense-mode toggle and delete option
        // (only for multi-leg journeys)
        if (hasMultipleLegs && journey != null)
          JourneyRouteHeader(
            journey: journey,
            expenseEntryMode: _expenseEntryMode,
            onExpenseEntryModeChanged: _onExpenseEntryModeChanged,
            onDeleteJourney: () => _showDeleteJourneyDialog(context),
          ),

        // Combined expense editor - shown only in single-expense mode, in
        // place of each leg's own Payment Details section.
        if (hasMultipleLegs &&
            _expenseEntryMode == JourneyExpenseEntryMode.singleExpense)
          _buildCombinedExpenseSection(context),

        // Leg editors - use shrinkWrap since we're in an unbounded context
        ListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: _legs.length + 1,
          // +1 for add button
          itemBuilder: (context, index) {
            if (index == _legs.length) {
              return _buildAddLegButton();
            }
            return _buildCollapsibleLegEditor(index);
          },
        ),

        // Journey summary footer (only for multi-leg journeys)
        if (hasMultipleLegs && journey != null)
          JourneySummaryFooter(
            journey: journey,
            targetCurrency: context.activeTrip.tripMetadata.budget.currency,
            expenseVersion: _expenseVersion,
          ),
      ],
    );
  }

  Widget _buildCombinedExpenseSection(BuildContext context) {
    final canonical = _legs.first;
    return EditorTheme.createSection(
      context: context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          EditorTheme.createSectionHeader(
            context,
            icon: Icons.account_balance_wallet,
            title: 'Payment Details',
            iconColor: Theme.of(context).brightness == Brightness.light
                ? AppColors.warning
                : AppColors.warningLight,
          ),
          const SizedBox(height: 12),
          ExpenditureEditTile(
            key: ValueKey('journey_expense_${canonical.id ?? 'new'}'),
            expenseFacade: canonical.expense,
            isEditable: true,
            callback: _handleCombinedExpenseUpdated,
          ),
        ],
      ),
    );
  }

  void _showDeleteJourneyDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete Journey'),
        content: Text(
          'This will delete all ${_legs.length} legs in this journey. '
          'This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              deleteEntireJourney(context);
              Navigator.of(context).pop();
            },
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  Widget _buildCollapsibleLegEditor(int index) {
    final leg = _legs[index];
    final isExpanded = _expandedStates[index];
    final isValid = leg.getValidationErrors().isEmpty;
    final canRemove = _legs.length > 1;

    // Get previous leg's arrival time for constraining departure picker.
    // _legs is kept sorted by departure time so we can use the index directly.
    DateTime? minDepartureDateTime;
    if (_legs.length > 1 && index > 0) {
      minDepartureDateTime = _legs[index - 1].arrivalDateTime;
    }

    return CollapsibleLegSection(
      leg: leg,
      legNumber: index + 1,
      isExpanded: isExpanded,
      isValid: isValid,
      canRemove: canRemove,
      onToggle: () => _toggleLegExpansion(index),
      onRemove: () => _removeLeg(index),
      onLegUpdated: ({bool needsRebuild = true}) =>
          _onLegUpdated(index, needsRebuild: needsRebuild),
      minDepartureDateTime: minDepartureDateTime,
      // In single-expense mode, the combined editor (shown above the legs
      // list) is the only place the journey's cost is edited.
      showExpenseSection: _expenseEntryMode == JourneyExpenseEntryMode.perLeg,
    );
  }

  Widget _buildAddLegButton() {
    final isLightTheme = Theme.of(context).brightness == Brightness.light;

    return Container(
      margin: const EdgeInsets.all(12),
      child: OutlinedButton.icon(
        onPressed: _addNewLeg,
        icon: const Icon(Icons.add),
        label: const Text('Add Connecting Leg'),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.all(16),
          side: BorderSide(
            color: isLightTheme
                ? AppColors.brandPrimary
                : AppColors.brandPrimaryLight,
            width: 2,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }
}

/// Compact visual representation of the journey route
class JourneyRouteHeader extends StatelessWidget {
  final TransitJourneyFacade journey;
  final JourneyExpenseEntryMode expenseEntryMode;
  final ValueChanged<JourneyExpenseEntryMode> onExpenseEntryModeChanged;
  final VoidCallback? onDeleteJourney;

  const JourneyRouteHeader({
    required this.journey,
    required this.expenseEntryMode,
    required this.onExpenseEntryModeChanged,
    this.onDeleteJourney,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final isLightTheme = Theme.of(context).brightness == Brightness.light;

    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isLightTheme
              ? [
                  AppColors.brandPrimary.withValues(alpha: 0.1),
                  AppColors.info.withValues(alpha: 0.1),
                ]
              : [
                  AppColors.brandPrimaryLight.withValues(alpha: 0.2),
                  AppColors.infoLight.withValues(alpha: 0.2),
                ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isLightTheme
              ? AppColors.brandPrimary.withValues(alpha: 0.3)
              : AppColors.brandPrimaryLight.withValues(alpha: 0.3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Route overview: city chips, transit icons and layover indicators.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: _buildRouteWidgets(context),
            ),
          ),
          const SizedBox(height: 12),
          Divider(
            height: 1,
            thickness: 1,
            color: isLightTheme
                ? AppColors.brandPrimary.withValues(alpha: 0.15)
                : AppColors.brandPrimaryLight.withValues(alpha: 0.15),
          ),
          const SizedBox(height: 12),
          // Expense display boundary (title + toggle), with the delete
          // action directly below so both stay close together without
          // squeezing the toggle's width (which previously caused its
          // labels to wrap).
          _ExpenseDisplayBoundary(
            selectedMode: expenseEntryMode,
            onChanged: onExpenseEntryModeChanged,
          ),
          if (onDeleteJourney != null) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: _DeleteJourneyButton(onPressed: onDeleteJourney!),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildRouteWidgets(BuildContext context) {
    final widgets = <Widget>[];

    for (var i = 0; i < journey.legs.length; i++) {
      final leg = journey.legs[i];

      // Add departure city (only for first leg)
      if (i == 0) {
        widgets.add(_CityChip(
          city: _getCityName(leg.departureLocation),
          isEndpoint: true,
        ));
      }

      // Add transit icon with connection line
      widgets.add(_ConnectionSegment(
        transitOption: leg.transitOption,
        duration: _formatFlightDuration(leg),
      ));

      // Add arrival city
      widgets.add(_CityChip(
        city: _getCityName(leg.arrivalLocation),
        isEndpoint: i == journey.legs.length - 1,
      ));

      // Add layover indicator (if not last leg)
      if (i < journey.legs.length - 1) {
        final layover = journey.getLayoverDuration(i);
        if (layover != null) {
          widgets.add(_LayoverChip(duration: layover));
        }
      }
    }

    return widgets;
  }

  String _getCityName(LocationFacade? location) {
    if (location == null) {
      return '?';
    }
    // Try city from context first, then name from context
    final city = location.context.city;
    if (city != null && city.isNotEmpty) {
      return city;
    }
    final name = location.context.name;
    if (name.isNotEmpty) {
      return name;
    }
    return '?';
  }

  String? _formatFlightDuration(TransitFacade leg) {
    if (leg.departureDateTime == null || leg.arrivalDateTime == null) {
      return null;
    }
    final duration = leg.arrivalDateTime!.difference(leg.departureDateTime!);
    final hours = duration.inHours;
    final minutes = duration.inMinutes % 60;
    if (hours > 0) {
      return '${hours}h${minutes > 0 ? ' ${minutes}m' : ''}';
    }
    return '${minutes}m';
  }
}

/// Groups the "Expense display" title together with the merged/per-leg
/// toggle under a single visual boundary, so the two are read as one
/// cohesive control rather than two unrelated widgets floating in the
/// header.
class _ExpenseDisplayBoundary extends StatelessWidget {
  final JourneyExpenseEntryMode selectedMode;
  final ValueChanged<JourneyExpenseEntryMode> onChanged;

  const _ExpenseDisplayBoundary({
    required this.selectedMode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final isLightTheme = Theme.of(context).brightness == Brightness.light;
    final accent =
        isLightTheme ? AppColors.brandPrimary : AppColors.brandPrimaryLight;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface.withValues(
              alpha: isLightTheme ? 0.7 : 0.35,
            ),
        borderRadius: BorderRadius.zero,
        border: Border.all(color: accent, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            context.localizations.expenseDisplay,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: accent,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: _ExpenseEntryModeToggle(
              selectedMode: selectedMode,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

/// "Delete Journey" action, placed directly below the expense-display
/// boundary so both the display-mode control and the destructive action
/// remain close together and equally accessible.
class _DeleteJourneyButton extends StatelessWidget {
  final VoidCallback onPressed;

  const _DeleteJourneyButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final isLightTheme = Theme.of(context).brightness == Brightness.light;
    final color = isLightTheme ? AppColors.error : AppColors.errorLight;

    return Material(
      color: isLightTheme
          ? AppColors.error.withValues(alpha: 0.1)
          : AppColors.error.withValues(alpha: 0.2),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: color.withValues(alpha: 0.4)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.delete_rounded, size: 18, color: color),
              const SizedBox(width: 6),
              Text(
                'Delete Journey',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Toggle between entering one combined cost for the whole journey
/// ("Merged") and entering a cost per leg ("Per leg").
class _ExpenseEntryModeToggle extends StatelessWidget {
  final JourneyExpenseEntryMode selectedMode;
  final ValueChanged<JourneyExpenseEntryMode> onChanged;

  const _ExpenseEntryModeToggle({
    required this.selectedMode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Journey expense entry mode',
      child: SegmentedButton<JourneyExpenseEntryMode>(
        showSelectedIcon: false,
        style: const ButtonStyle(
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: WidgetStatePropertyAll(
            TextStyle(overflow: TextOverflow.visible),
          ),
          padding: WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 4),
          ),
        ),
        segments: [
          ButtonSegment(
            value: JourneyExpenseEntryMode.singleExpense,
            icon: const Icon(Icons.call_merge_rounded, size: 16),
            label: Text(
              context.localizations.mergeLegs,
              softWrap: false,
              maxLines: 1,
              overflow: TextOverflow.visible,
            ),
          ),
          ButtonSegment(
            value: JourneyExpenseEntryMode.perLeg,
            icon: const Icon(Icons.list_alt_rounded, size: 16),
            label: Text(
              context.localizations.showLegs,
              softWrap: false,
              maxLines: 1,
              overflow: TextOverflow.visible,
            ),
          ),
        ],
        selected: {selectedMode},
        onSelectionChanged: (selection) => onChanged(selection.first),
      ),
    );
  }
}

/// Chip displaying city name
class _CityChip extends StatelessWidget {
  final String city;
  final bool isEndpoint;

  const _CityChip({required this.city, required this.isEndpoint});

  @override
  Widget build(BuildContext context) {
    final isLightTheme = Theme.of(context).brightness == Brightness.light;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isEndpoint
            ? (isLightTheme
                ? AppColors.brandPrimary.withValues(alpha: 0.2)
                : AppColors.brandPrimaryLight.withValues(alpha: 0.3))
            : (isLightTheme ? Colors.grey.shade200 : Colors.grey.shade700),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isEndpoint
              ? (isLightTheme
                  ? AppColors.brandPrimary
                  : AppColors.brandPrimaryLight)
              : Colors.grey.shade400,
        ),
      ),
      child: Text(
        city,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              fontWeight: isEndpoint ? FontWeight.bold : FontWeight.normal,
              color: isEndpoint
                  ? (isLightTheme
                      ? AppColors.brandPrimary
                      : AppColors.brandPrimaryLight)
                  : null,
            ),
      ),
    );
  }
}

/// Connection line segment with transit icon
class _ConnectionSegment extends StatelessWidget {
  final TransitOption transitOption;
  final String? duration;

  const _ConnectionSegment({
    required this.transitOption,
    this.duration,
  });

  IconData _getTransitIcon() {
    switch (transitOption) {
      case TransitOption.flight:
        return Icons.flight;
      case TransitOption.train:
        return Icons.train;
      case TransitOption.bus:
        return Icons.directions_bus;
      case TransitOption.ferry:
      case TransitOption.cruise:
        return Icons.directions_boat;
      case TransitOption.taxi:
        return Icons.local_taxi;
      case TransitOption.walk:
        return Icons.directions_walk;
      default:
        return Icons.directions_car;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 20,
                height: 2,
                color: AppColors.info,
              ),
              Icon(
                _getTransitIcon(),
                size: 18,
                color: AppColors.info,
              ),
              Container(
                width: 20,
                height: 2,
                color: AppColors.info,
              ),
            ],
          ),
          if (duration != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                duration!,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Colors.grey.shade600,
                    ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Layover duration indicator
class _LayoverChip extends StatelessWidget {
  final Duration duration;

  const _LayoverChip({required this.duration});

  @override
  Widget build(BuildContext context) {
    final isLightTheme = Theme.of(context).brightness == Brightness.light;
    final hours = duration.inHours;
    final minutes = duration.inMinutes % 60;
    final text = hours > 0 ? '${hours}h ${minutes}m' : '${minutes}m';

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 4),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: isLightTheme
            ? AppColors.warning.withValues(alpha: 0.15)
            : AppColors.warningLight.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: isLightTheme ? AppColors.warning : AppColors.warningLight,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

/// Collapsible section for editing a single leg
class CollapsibleLegSection extends StatelessWidget {
  final TransitFacade leg;
  final int legNumber;
  final bool isExpanded;
  final bool isValid;
  final bool canRemove;
  final VoidCallback onToggle;
  final VoidCallback onRemove;
  final void Function({bool needsRebuild}) onLegUpdated;

  /// Minimum allowed departure date time (previous leg's arrival time)
  final DateTime? minDepartureDateTime;

  /// Whether this leg's own Payment Details section should be shown. Hidden
  /// when the journey is in single-expense mode, since the combined editor
  /// (shown once, above the legs list) covers the whole journey's cost.
  final bool showExpenseSection;

  const CollapsibleLegSection({
    required this.leg,
    required this.legNumber,
    required this.isExpanded,
    required this.isValid,
    required this.canRemove,
    required this.onToggle,
    required this.onRemove,
    required this.onLegUpdated,
    this.minDepartureDateTime,
    this.showExpenseSection = true,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final isLightTheme = Theme.of(context).brightness == Brightness.light;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isValid
              ? (isLightTheme ? Colors.grey.shade300 : Colors.grey.shade700)
              : (isLightTheme ? AppColors.error : AppColors.errorLight),
          width: isValid ? 1 : 2,
        ),
      ),
      child: Column(
        children: [
          // Header (always visible)
          _LegSectionHeader(
            leg: leg,
            legNumber: legNumber,
            isExpanded: isExpanded,
            isValid: isValid,
            canRemove: canRemove,
            onToggle: onToggle,
            onRemove: onRemove,
          ),

          // Expanded content
          AnimatedCrossFade(
            firstChild: const SizedBox.shrink(),
            secondChild: Padding(
              padding: const EdgeInsets.all(12),
              child: TravelEditor(
                key: ValueKey('travel_${leg.id ?? 'new_$legNumber'}'),
                transitFacade: leg,
                onTransitUpdated: onLegUpdated,
                minDepartureDateTime: minDepartureDateTime,
                showExpenseSection: showExpenseSection,
              ),
            ),
            crossFadeState: isExpanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 200),
          ),
        ],
      ),
    );
  }
}

/// Collapsed header showing leg summary
class _LegSectionHeader extends StatelessWidget {
  final TransitFacade leg;
  final int legNumber;
  final bool isExpanded;
  final bool isValid;
  final bool canRemove;
  final VoidCallback onToggle;
  final VoidCallback onRemove;

  const _LegSectionHeader({
    required this.leg,
    required this.legNumber,
    required this.isExpanded,
    required this.isValid,
    required this.canRemove,
    required this.onToggle,
    required this.onRemove,
  });

  String _getCityName(LocationFacade? location) {
    if (location == null) {
      return '?';
    }
    // Try city from context first, then name from context
    final city = location.context.city;
    if (city != null && city.isNotEmpty) {
      return city;
    }
    final name = location.context.name;
    if (name.isNotEmpty) {
      return name;
    }
    return '?';
  }

  String _formatLegTimes() {
    final dep = leg.departureDateTime;
    final arr = leg.arrivalDateTime;
    if (dep == null && arr == null) {
      return 'Times not set';
    }

    final depLocal = dep == null
        ? null
        : LocationTimezoneDateTime.decodeUtcToWallClock(
            storedDateTime: dep,
            location: leg.departureLocation,
          );

    final depStr = dep != null
        ? '${depLocal!.day}/${depLocal.month} '
            '${LocationTimezoneDateTime.formatHourMinuteAmPm(storedDateTime: dep, location: leg.departureLocation)}'
        : '--';
    final arrStr = arr != null
        ? LocationTimezoneDateTime.formatHourMinuteAmPm(
            storedDateTime: arr,
            location: leg.arrivalLocation,
          )
        : '--';
    return '$depStr → $arrStr';
  }

  @override
  Widget build(BuildContext context) {
    final isLightTheme = Theme.of(context).brightness == Brightness.light;

    return InkWell(
      onTap: onToggle,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            // Leg number badge
            _LegNumberBadge(number: legNumber, isValid: isValid),
            const SizedBox(width: 12),

            // Route summary
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_getCityName(leg.departureLocation)} → ${_getCityName(leg.arrivalLocation)}',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _formatLegTimes(),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: isLightTheme
                              ? Colors.grey.shade600
                              : Colors.grey.shade400,
                        ),
                  ),
                ],
              ),
            ),

            // Remove button (if allowed) – override global IconButton theme so
            // the green brandPrimary background from the theme does not hide
            // the error-coloured icon.
            if (canRemove)
              IconButton(
                icon: Icon(
                  Icons.cancel_rounded,
                  size: 20,
                  color: isLightTheme ? AppColors.error : AppColors.errorLight,
                ),
                onPressed: onRemove,
                tooltip: 'Remove leg',
                style: ButtonStyle(
                  backgroundColor: const WidgetStatePropertyAll(
                    Colors.transparent,
                  ),
                  foregroundColor: WidgetStatePropertyAll(
                    isLightTheme ? AppColors.error : AppColors.errorLight,
                  ),
                  iconColor: WidgetStatePropertyAll(
                    isLightTheme ? AppColors.error : AppColors.errorLight,
                  ),
                  overlayColor: WidgetStatePropertyAll(
                    (isLightTheme ? AppColors.error : AppColors.errorLight)
                        .withValues(alpha: 0.12),
                  ),
                  shape: const WidgetStatePropertyAll(CircleBorder()),
                ),
              ),

            // Expand/collapse indicator
            Icon(
              isExpanded ? Icons.expand_less : Icons.expand_more,
              color: Colors.grey,
            ),
          ],
        ),
      ),
    );
  }
}

/// Leg number badge with validation indicator
class _LegNumberBadge extends StatelessWidget {
  final int number;
  final bool isValid;

  const _LegNumberBadge({required this.number, required this.isValid});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: isValid ? AppColors.brandPrimary : AppColors.error,
        shape: BoxShape.circle,
      ),
      child: Center(
        child: isValid
            ? Text(
                '$number',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
              )
            : const Icon(Icons.error, color: Colors.white, size: 16),
      ),
    );
  }
}

/// Journey summary footer with total expense converted to trip currency
class JourneySummaryFooter extends StatefulWidget {
  final TransitJourneyFacade journey;

  /// Target currency for expense display (usually trip's default currency)
  final String targetCurrency;

  /// Bumped by the parent editor whenever any leg's expense data changes, so
  /// the total can be recalculated without requiring the whole editor (and
  /// its text fields) to rebuild.
  final ValueListenable<int>? expenseVersion;

  const JourneySummaryFooter({
    required this.journey,
    required this.targetCurrency,
    this.expenseVersion,
    super.key,
  });

  @override
  State<JourneySummaryFooter> createState() => _JourneySummaryFooterState();
}

class _JourneySummaryFooterState extends State<JourneySummaryFooter> {
  double _totalExpense = 0.0;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    widget.expenseVersion?.addListener(_calculateTotalExpense);
    _calculateTotalExpense();
  }

  @override
  void didUpdateWidget(covariant JourneySummaryFooter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expenseVersion != widget.expenseVersion) {
      oldWidget.expenseVersion?.removeListener(_calculateTotalExpense);
      widget.expenseVersion?.addListener(_calculateTotalExpense);
    }
    if (oldWidget.journey != widget.journey ||
        oldWidget.targetCurrency != widget.targetCurrency) {
      _calculateTotalExpense();
    }
  }

  @override
  void dispose() {
    widget.expenseVersion?.removeListener(_calculateTotalExpense);
    super.dispose();
  }

  Future<void> _calculateTotalExpense() async {
    setState(() {
      _isLoading = true;
      _totalExpense = 0.0;
    });

    final currencyConverter = context.apiServicesRepository.currencyConverter;
    final service = TransitJourneyServiceFacade(
      context.activeTrip.transitCollection,
      currencyConverter: currencyConverter,
    );

    await for (final amount in service.getTotalExpenseStream(
      legs: widget.journey.legs,
      targetCurrency: widget.targetCurrency,
    )) {
      if (mounted) {
        setState(() {
          _totalExpense = amount;
          _isLoading = false;
        });
      }
    }

    if (mounted && _isLoading) {
      setState(() {
        _isLoading = false;
      });
    }
  }

  String? _calculateTotalDuration() {
    final firstLegDepartureDateTime =
        widget.journey.legs.first.departureDateTime;
    final lastLegArrivalDateTime = widget.journey.legs.last.arrivalDateTime;
    if (firstLegDepartureDateTime == null || lastLegArrivalDateTime == null) {
      return null;
    }
    final duration =
        lastLegArrivalDateTime.difference(firstLegDepartureDateTime);
    final hours = duration.inHours;
    final minutes = duration.inMinutes % 60;
    if (hours > 0) {
      return '${hours}h ${minutes}m';
    }
    return '${minutes}m';
  }

  @override
  Widget build(BuildContext context) {
    final isLightTheme = Theme.of(context).brightness == Brightness.light;
    final totalDuration = _calculateTotalDuration();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isLightTheme ? Colors.grey.shade100 : Colors.grey.shade900,
        border: Border(
          top: BorderSide(
            color: isLightTheme ? Colors.grey.shade300 : Colors.grey.shade700,
          ),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _SummaryItem(
            icon: Icons.flight_takeoff,
            label:
                '${widget.journey.legs.length} leg${widget.journey.legs.length > 1 ? 's' : ''}',
          ),
          if (totalDuration != null)
            _SummaryItem(
              icon: Icons.schedule,
              label: totalDuration,
            ),
          _isLoading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : _SummaryItem(
                  icon: Icons.payments,
                  label:
                      '${_totalExpense.toStringAsFixed(2)} ${widget.targetCurrency}',
                ),
        ],
      ),
    );
  }
}

/// Summary item for footer
class _SummaryItem extends StatelessWidget {
  final IconData icon;
  final String label;

  const _SummaryItem({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: AppColors.info),
        const SizedBox(width: 4),
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
        ),
      ],
    );
  }
}
