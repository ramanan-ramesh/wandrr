import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:wandrr/data/app/repository_extensions.dart';
import 'package:wandrr/data/trip/models/budgeting/currency_data.dart';
import 'package:wandrr/data/trip/models/budgeting/expense.dart';
import 'package:wandrr/data/trip/models/budgeting/money.dart';
import 'package:wandrr/l10n/extension.dart';
import 'package:wandrr/presentation/app/theming/app_colors.dart';
import 'package:wandrr/presentation/app/widgets/text.dart';
import 'package:wandrr/presentation/trip/repository_extensions.dart';
import 'package:wandrr/presentation/trip/widgets/chrome_tab.dart';
import 'package:wandrr/presentation/trip/widgets/money_edit_field.dart';
import 'package:wandrr/presentation/trip/widgets/total_expense_display.dart';

import 'paid_by_tab.dart';
import 'split_by_tab.dart';

typedef ExpenditureUpdatedCallback = void Function(
    Map<String, double> paidBy, List<String> splitBy, Money totalExpense,
    {required bool isPaid});

class ExpenditureEditTile extends StatefulWidget {
  final Map<String, double> paidBy;
  final List<String> splitBy;
  final String currency;
  final bool isPaid;
  final bool isEditable;
  final ExpenditureUpdatedCallback? callback;

  ExpenditureEditTile(
      {required ExpenseFacade expenseFacade,
      required this.isEditable,
      super.key,
      this.callback})
      : paidBy = expenseFacade.paidBy,
        splitBy = expenseFacade.splitBy,
        currency = expenseFacade.totalExpense.currency,
        isPaid = expenseFacade.isPaid;

  @override
  State<ExpenditureEditTile> createState() => _ExpenditureEditTileState();
}

class _ExpenditureEditTileState extends State<ExpenditureEditTile>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late CurrencyData _currentCurrencyInfo;
  late final ValueNotifier<Money> _totalExpenseValueNotifier;
  late Map<String, double> _currentPaidBy;
  late List<String> _currentSplitBy;
  late bool _isPaid;
  bool _isConvertingToTripCurrency = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _totalExpenseValueNotifier = ValueNotifier<Money>(Money(
        currency: widget.currency,
        amount: widget.paidBy.values
            .fold(0.0, (previousValue, element) => previousValue + element)));
    _initializeExpense();
  }

  @override
  void didUpdateWidget(covariant ExpenditureEditTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!mapEquals(_currentPaidBy, widget.paidBy) ||
        !listEquals(_currentSplitBy, widget.splitBy) ||
        _currentCurrencyInfo.code != widget.currency ||
        _isPaid != widget.isPaid) {
      setState(_initializeExpense);
    }
  }

  @override
  Widget build(BuildContext context) {
    _initializeContributors(context);
    if (widget.isEditable) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildPaidToggle(context),
          const SizedBox(height: 8),
          if (_currentSplitBy.length == 1)
            _createTotalExpenseField(context, true)
          else
            _createEditorForMultipleContributors(context),
        ],
      );
    } else {
      return _createReadonlyExpenditureTile(context);
    }
  }

  void _initializeExpense() {
    _currentPaidBy = Map.from(widget.paidBy);
    _currentSplitBy = List.from(widget.splitBy);
    _isPaid = widget.isPaid;
    _currentCurrencyInfo = context.supportedCurrencies
        .firstWhere((element) => element.code == widget.currency);
    _recalculateTotalExpense();
  }

  void _recalculateTotalExpense() {
    _totalExpenseValueNotifier.value = Money(
        currency: _currentCurrencyInfo.code,
        amount: _currentPaidBy.values
            .fold(0.0, (previousValue, element) => previousValue + element));
  }

  Widget _createEditorForMultipleContributors(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 16.0),
          child: ValueListenableBuilder(
              valueListenable: _totalExpenseValueNotifier,
              builder: (context, value, child) {
                // Use TotalExpenseDisplay for read-only total with currency picker
                return TotalExpenseDisplay(
                  amount: value.amount,
                  selectedCurrency: _currentCurrencyInfo,
                  isCurrencyEditable: !_isPaid,
                  onCurrencySelected: (_) {
                    setState(() {
                      _currentCurrencyInfo = _;
                      _recalculateTotalExpense();
                      _invokeUpdatedCallback();
                    });
                  },
                );
              }),
        ),
        _buildTabBar(context),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 300, minHeight: 200),
          child: TabBarView(
            controller: _tabController,
            children: [
              _buildPaidByTab(),
              _buildSplitByPage(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _createReadonlyExpenditureTile(BuildContext context) {
    var formattedText = context.budgetingService
        .formatCurrency(_totalExpenseValueNotifier.value);
    final amountText = FittedBox(
      fit: BoxFit.scaleDown,
      child: PlatformTextElements.createSubHeader(
          context: context, shouldBold: widget.isEditable, text: formattedText),
    );
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2.0),
          child: widget.isPaid
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildPaidIndicator(context),
                    const SizedBox(width: 4),
                    Flexible(child: amountText),
                  ],
                )
              : amountText,
        ),
      ],
    );
  }

  Widget _buildPaidIndicator(BuildContext context) {
    final paidText = context.localizations.paid;
    return Tooltip(
      message: paidText,
      child: Icon(
        Icons.check_circle_rounded,
        size: 16,
        semanticLabel: paidText,
        color: Theme.of(context).brightness == Brightness.light
            ? AppColors.success
            : AppColors.successLight,
      ),
    );
  }

  Widget _buildPaidToggle(BuildContext context) {
    final localizations = context.localizations;
    final tripCurrency = context.activeTrip.tripMetadata.budget.currency;
    final isLightTheme = Theme.of(context).brightness == Brightness.light;
    final Widget leading;
    if (_isConvertingToTripCurrency) {
      leading = const SizedBox.square(
          dimension: 24, child: CircularProgressIndicator(strokeWidth: 2));
    } else {
      leading = Icon(
        _isPaid ? Icons.check_circle_rounded : Icons.pending_outlined,
        color: _isPaid
            ? (isLightTheme ? AppColors.success : AppColors.successLight)
            : Theme.of(context).colorScheme.onSurfaceVariant,
      );
    }
    return SwitchListTile(
      key: const Key('ExpenditureEditTile_PaidToggle'),
      contentPadding: EdgeInsets.zero,
      dense: true,
      secondary: leading,
      title: Text(localizations.alreadyPaid),
      subtitle: Text(_isPaid
          ? localizations.alreadyPaidSubtitle(tripCurrency)
          : localizations.notYetPaidSubtitle(tripCurrency)),
      value: _isPaid,
      onChanged: _isConvertingToTripCurrency ? null : _onPaidToggled,
    );
  }

  Future<void> _onPaidToggled(bool isPaid) async {
    if (!isPaid) {
      setState(() => _isPaid = false);
      _invokeUpdatedCallback();
      return;
    }

    final tripCurrency = context.activeTrip.tripMetadata.budget.currency;
    if (_currentCurrencyInfo.code == tripCurrency) {
      setState(() => _isPaid = true);
      _invokeUpdatedCallback();
      return;
    }

    final budgetingService = context.budgetingService;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final localizations = context.localizations;
    final tripCurrencyInfo = context.supportedCurrencies
        .firstWhere((currency) => currency.code == tripCurrency);
    final hasAmounts = _currentPaidBy.values.any((amount) => amount != 0);

    setState(() => _isConvertingToTripCurrency = true);
    final convertedPaidBy = await budgetingService.convertToTripCurrency(
        _currentPaidBy, _currentCurrencyInfo.code);
    if (!mounted) {
      return;
    }
    if (convertedPaidBy == null) {
      setState(() => _isConvertingToTripCurrency = false);
      messenger?.showSnackBar(SnackBar(
          content:
              Text(localizations.tripCurrencyConversionFailed(tripCurrency))));
      return;
    }
    setState(() {
      _isConvertingToTripCurrency = false;
      _isPaid = true;
      _currentPaidBy = convertedPaidBy;
      _currentCurrencyInfo = tripCurrencyInfo;
      _recalculateTotalExpense();
    });
    _invokeUpdatedCallback();
    if (hasAmounts) {
      messenger?.showSnackBar(SnackBar(
          content: Text(localizations.convertedToTripCurrency(tripCurrency))));
    }
  }

  Widget _createTotalExpenseField(
      BuildContext context, bool canEditAmountField) {
    return PlatformMoneyEditField(
      key: const ValueKey('single_contributor_money_field'),
      isAmountEditable: canEditAmountField,
      initialAmount: _totalExpenseValueNotifier.value.amount,
      selectedCurrency: _currentCurrencyInfo,
      currencyLock: _isPaid ? CurrencyLock.paidExpense : CurrencyLock.none,
      onAmountUpdated: (_) {
        _currentPaidBy[context.activeUser!.userName] = _;
        _recalculateTotalExpense();
        _invokeUpdatedCallback();
      },
      onCurrencySelected: (_) {
        setState(() {
          _currentCurrencyInfo = _;
          _recalculateTotalExpense();
          _invokeUpdatedCallback();
        });
      },
    );
  }

  Widget _buildTabBar(BuildContext context) {
    return ChromeTabBar(
      iconsAndTitles: {
        Icons.payments_rounded: context.localizations.paidBy,
        Icons.group_rounded: 'Split Among',
      },
      tabController: _tabController,
    );
  }

  void _invokeUpdatedCallback() {
    widget.callback?.call(
        _currentPaidBy, _currentSplitBy, _totalExpenseValueNotifier.value,
        isPaid: _isPaid);
  }

  void _initializeContributors(BuildContext context) {
    var contributors = context.activeTrip.tripMetadata.contributors;
    var allContributors = List.from(contributors);
    allContributors.sort();
    _currentCurrencyInfo = context.supportedCurrencies.firstWhere(
        (element) => element.code == _totalExpenseValueNotifier.value.currency);
  }

  Widget _buildPaidByTab() {
    return PaidByTab(
      paidBy: _currentPaidBy,
      callback: (paidBy) {
        _currentPaidBy = Map.from(paidBy);
        _recalculateTotalExpense();
        _invokeUpdatedCallback();
      },
      defaultCurrencySymbol: _currentCurrencyInfo.symbol,
    );
  }

  Widget _buildSplitByPage() {
    return SplitByTab(
        callback: (splitBy) {
          _currentSplitBy = List.from(splitBy);
          _invokeUpdatedCallback();
        },
        splitBy: _currentSplitBy);
  }
}
