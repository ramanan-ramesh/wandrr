import 'package:flutter/material.dart';
import 'package:wandrr/data/trip/models/budgeting/currency_data.dart';
import 'package:wandrr/l10n/extension.dart';
import 'package:wandrr/presentation/app/theming/app_colors.dart';
import 'package:wandrr/presentation/trip/repository_extensions.dart';

/// Read-only total expense display with a currency picker button.
/// The amount is displayed as plain text (not editable) with a button
/// to change the currency that opens a searchable dropdown.
class TotalExpenseDisplay extends StatefulWidget {
  final double amount;
  final CurrencyData selectedCurrency;
  final Function(CurrencyData) onCurrencySelected;

  /// When false, the currency is locked because the expense is already paid.
  final bool isCurrencyEditable;

  const TotalExpenseDisplay({
    required this.amount,
    required this.selectedCurrency,
    required this.onCurrencySelected,
    this.isCurrencyEditable = true,
    super.key,
  });

  @override
  State<TotalExpenseDisplay> createState() => _TotalExpenseDisplayState();
}

class _TotalExpenseDisplayState extends State<TotalExpenseDisplay> {
  bool _isSearchingCurrency = false;
  late TextEditingController _searchController;
  late List<CurrencyData> _filteredCurrencies;
  late double _previousAmount;
  final FocusNode _searchFocusNode = FocusNode();
  final GlobalKey _buttonKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
    _filteredCurrencies = context.supportedCurrencies.toList();
    _previousAmount = widget.amount;
  }

  @override
  void didUpdateWidget(covariant TotalExpenseDisplay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.amount != widget.amount) {
      _previousAmount = oldWidget.amount;
    }
    if (!widget.isCurrencyEditable && _isSearchingCurrency) {
      _isSearchingCurrency = false;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _toggleMode() {
    setState(() {
      _isSearchingCurrency = !_isSearchingCurrency;
      if (_isSearchingCurrency) {
        _searchController.clear();
        _filteredCurrencies = context.supportedCurrencies.toList();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _searchFocusNode.requestFocus();
        });
      }
    });
  }

  void _updateSearch(String searchText) {
    setState(() {
      if (searchText.isEmpty) {
        _filteredCurrencies = context.supportedCurrencies.toList();
      } else {
        final searchLower = searchText.toLowerCase();
        final byName = context.supportedCurrencies.where(
          (c) => c.name.toLowerCase().contains(searchLower),
        );
        final byCode = context.supportedCurrencies.where(
          (c) => c.code.toLowerCase().contains(searchLower),
        );
        _filteredCurrencies = [
          ...byName,
          ...byCode.where((c) => !byName.contains(c))
        ];
      }
    });
  }

  void _selectCurrency(CurrencyData currency) {
    setState(() {
      _isSearchingCurrency = false;
    });
    widget.onCurrencySelected(currency);
  }

  @override
  Widget build(BuildContext context) {
    if (_isSearchingCurrency) {
      return _buildCurrencySearchMode(context);
    } else {
      return _buildDisplayMode(context);
    }
  }

  Widget _wrapWithLockedTooltip(Widget child) {
    if (widget.isCurrencyEditable) {
      return child;
    }
    return Tooltip(
        message: context.localizations.paidExpenseCurrencyLocked, child: child);
  }

  Widget _buildDisplayMode(BuildContext context) {
    final isLightTheme = Theme.of(context).brightness == Brightness.light;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: isLightTheme
            ? Colors.grey.shade100
            : Colors.grey.shade800.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isLightTheme ? Colors.grey.shade300 : Colors.grey.shade700,
        ),
      ),
      child: Row(
        key: _buttonKey,
        children: [
          // Currency button
          _wrapWithLockedTooltip(
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: widget.isCurrencyEditable ? _toggleMode : null,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: isLightTheme
                        ? AppColors.brandPrimary.withValues(alpha: 0.1)
                        : AppColors.brandPrimaryLight.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isLightTheme
                          ? AppColors.brandPrimary.withValues(alpha: 0.3)
                          : AppColors.brandPrimaryLight.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.selectedCurrency.symbol,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: isLightTheme
                                  ? AppColors.brandPrimary
                                  : AppColors.brandPrimaryLight,
                            ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        widget.isCurrencyEditable
                            ? Icons.arrow_drop_down
                            : Icons.lock_outline_rounded,
                        size: widget.isCurrencyEditable ? 20 : 16,
                        color: isLightTheme
                            ? AppColors.brandPrimary
                            : AppColors.brandPrimaryLight,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          // Amount display (read-only)
          Expanded(
            child: TweenAnimationBuilder<double>(
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
              tween: Tween<double>(
                begin: _previousAmount,
                end: widget.amount,
              ),
              builder: (context, animatedAmount, _) {
                return Text(
                  animatedAmount.toStringAsFixed(2),
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCurrencySearchMode(BuildContext context) {
    final isLightTheme = Theme.of(context).brightness == Brightness.light;

    return TapRegion(
      onTapOutside: (_) {
        if (_isSearchingCurrency) {
          _toggleMode();
        }
      },
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: isLightTheme ? Colors.white : Colors.grey.shade900,
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.1),
              blurRadius: 8,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Search field that replaces the totalExpense display
            Padding(
              padding: const EdgeInsets.all(8.0),
              child: TextField(
                scrollPadding: const EdgeInsets.only(top: 24.0, bottom: 50),
                controller: _searchController,
                focusNode: _searchFocusNode,
                autofocus: true,
                onChanged: _updateSearch,
                decoration: InputDecoration(
                  hintText: context.localizations.searchForCurrency,
                  prefixIcon: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: const Icon(Icons.search),
                  ),
                  prefixIconConstraints: const BoxConstraints(minWidth: 60),
                  suffixIcon: IconButton(
                    onPressed: _toggleMode,
                    icon: const Icon(
                      Icons.close,
                    ),
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                textInputAction: TextInputAction.done,
              ),
            ),
            // Currency list
            if (_filteredCurrencies.isNotEmpty)
              Container(
                constraints: const BoxConstraints(maxHeight: 250),
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  shrinkWrap: true,
                  itemCount: _filteredCurrencies.length,
                  itemBuilder: (context, index) {
                    final currency = _filteredCurrencies[index];
                    final isSelected = currency == widget.selectedCurrency;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2.0),
                      child: ListTile(
                        dense: true,
                        selected: isSelected,
                        selectedTileColor: isLightTheme
                            ? AppColors.brandPrimary.withValues(alpha: 0.1)
                            : AppColors.brandPrimaryLight
                                .withValues(alpha: 0.1),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        onTap: () => _selectCurrency(currency),
                        leading: Text(
                          currency.symbol,
                          style:
                              Theme.of(context).textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                        ),
                        title: Text(
                          currency.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(currency.code),
                        trailing: isSelected
                            ? Icon(
                                Icons.check,
                                color: isLightTheme
                                    ? AppColors.success
                                    : AppColors.successLight,
                              )
                            : null,
                      ),
                    );
                  },
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
