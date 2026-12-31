# SharedExpenseDetails

## Requirements

### SharedExpenseDetails

#### SharedExpenseDetails.PaidBy

- **REQ_EXD_002**: The paid-by section shows trip contributors who can be recorded as payers.

- **REQ_EXD_003**: The user can enter paid amounts for one or more contributors.

##### SharedExpenseDetails.PaidBy.Total

- **REQ_EXD_004**: The total expense amount is calculated from the paid-by amounts.

##### SharedExpenseDetails.PaidBy.Validation

- **REQ_EXD_005**: Expense details require at least one payer entry before they can be saved.

#### SharedExpenseDetails.SplitBy

- **REQ_EXD_006**: The split-by section shows trip contributors who can share the expense.

- **REQ_EXD_007**: The user can include or exclude contributors from the split.

##### SharedExpenseDetails.SplitBy.Validation

- **REQ_EXD_008**: Expense details require at least one split participant before they can be saved.

#### SharedExpenseDetails.Currency

- **REQ_EXD_009**: The user can choose the expense currency from supported currencies.

- **REQ_EXD_010**: Each currency option identifies its code, name, and symbol when available.

- **REQ_EXD_011**: Changing currency updates the displayed total currency.

#### SharedExpenseDetails.PaymentStatus

- **REQ_EXD_015**: Expense details let the user mark whether the expense has already been paid.

- **REQ_EXD_016**: New expense-bearing items start as not yet paid.

- **REQ_EXD_017**: The payment status explains that a paid expense is recorded in the trip currency so its exchange rate stays locked.

- **REQ_EXD_018**: While an expense is marked as paid, its currency is the trip currency and cannot be changed; the user is told why when trying to change it.

- **REQ_EXD_019**: Marking an expense recorded in another currency as paid converts its amounts into the trip currency at the current exchange rate, and the user is told the amounts can be adjusted to match what was actually paid.

- **REQ_EXD_020**: If the amounts cannot be converted into the trip currency, the expense stays not yet paid and the user is told to check the connection and try again.

- **REQ_EXD_021**: The user can mark a paid expense as not yet paid again, which keeps its amounts in the trip currency and allows its currency to be changed.

- **REQ_EXD_022**: Expense-bearing stays, transits, sights, standalone expenses, and multi-leg journey expenses all support payment status.

- **REQ_EXD_023**: The total of a paid expense does not change when exchange rates change.

#### SharedExpenseDetails.LiveUpdates

- **REQ_EXD_012**: Changes to payers, split participants, amounts, or currency immediately update the parent editor's validation and displayed totals.

#### SharedExpenseDetails.ContributorDefaults

- **REQ_EXD_013**: New expense-bearing items start with all current trip contributors available as payers.

- **REQ_EXD_014**: New expense-bearing items start with all current trip contributors included in the split.
