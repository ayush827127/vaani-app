// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appName => 'Vaani';

  @override
  String get aiStoreManagerTagline => 'AI Store Manager';

  @override
  String get speakBillDone => 'Speak. Bill. Done.';

  @override
  String get home => 'Home';

  @override
  String get items => 'Items';

  @override
  String get billing => 'Billing';

  @override
  String get customers => 'Customers';

  @override
  String get reports => 'Reports';

  @override
  String get bills => 'Bills';

  @override
  String get aiManager => 'AI Manager';

  @override
  String get settings => 'Settings';

  @override
  String get profile => 'Profile';

  @override
  String get help => 'Help';

  @override
  String get logout => 'Logout';

  @override
  String get newBill => 'New Bill';

  @override
  String get notifications => 'Notifications';

  @override
  String get language => 'Language';

  @override
  String get theme => 'Theme';

  @override
  String get save => 'Save';

  @override
  String get cancel => 'Cancel';

  @override
  String get delete => 'Delete';

  @override
  String get search => 'Search';

  @override
  String get today => 'Today';

  @override
  String get viewAll => 'View All';

  @override
  String get update => 'Update';

  @override
  String get edit => 'Edit';

  @override
  String get export => 'Export';

  @override
  String get import => 'Import';

  @override
  String get backup => 'Backup';

  @override
  String get restore => 'Restore';

  @override
  String get preferences => 'Preferences';

  @override
  String get tax => 'Tax';

  @override
  String get discount => 'Discount';

  @override
  String get total => 'Total';

  @override
  String get subtotal => 'Subtotal';

  @override
  String get payment => 'Payment';

  @override
  String get cash => 'Cash';

  @override
  String get upi => 'UPI';

  @override
  String get card => 'Card';

  @override
  String get credit => 'Credit';

  @override
  String get mixed => 'Mixed';

  @override
  String get item => 'Item';

  @override
  String get quantity => 'Quantity';

  @override
  String get price => 'Price';

  @override
  String get category => 'Category';

  @override
  String get margin => 'Margin';

  @override
  String get invoice => 'Invoice';

  @override
  String get paid => 'Paid';

  @override
  String get pending => 'Pending';

  @override
  String get completed => 'Completed';

  @override
  String get draft => 'Draft';

  @override
  String get proceed => 'Proceed';

  @override
  String get walkInCustomer => 'Walk-in Customer';

  @override
  String get walkIn => 'Walk-in';

  @override
  String get customerLabel => 'Customer';

  @override
  String get revenue => 'Revenue';

  @override
  String get profit => 'Profit';

  @override
  String get inventory => 'Inventory';

  @override
  String get stock => 'Stock';

  @override
  String get todaysSales => 'Today\'s Sales';

  @override
  String get recentBills => 'Recent Bills';

  @override
  String get recentBillsSubtitle => 'Your latest transactions';

  @override
  String get quickActions => 'Quick Actions';

  @override
  String get quickActionsSubtitle => 'Everything you need, in one place.';

  @override
  String get appTagline => 'Bolo · Bill Banao · Business Badhao';

  @override
  String get qaViewManage => 'View & manage';

  @override
  String get qaManageStock => 'Manage stock';

  @override
  String get qaViewAndAdd => 'View & Add';

  @override
  String get qaQuickAdd => 'Quick add';

  @override
  String get qaSalesInsights => 'Sales & insights';

  @override
  String get qaVoiceSmart => 'Voice & Smart';

  @override
  String get all => 'All';

  @override
  String get clear => 'Clear';

  @override
  String get change => 'Change';

  @override
  String get remove => 'Remove';

  @override
  String get apply => 'Apply';

  @override
  String get next => 'Next';

  @override
  String get skip => 'Skip';

  @override
  String get date => 'Date';

  @override
  String get phone => 'Phone';

  @override
  String get address => 'Address';

  @override
  String get or => 'or';

  @override
  String get download => 'Download';

  @override
  String get gst => 'GST';

  @override
  String get currency => 'Currency';

  @override
  String get required => 'Required';

  @override
  String get enabled => 'Enabled';

  @override
  String get disabled => 'Disabled';

  @override
  String get fromYesterday => 'from yesterday';

  @override
  String get newCustomers => 'New Customers';

  @override
  String get todaysProfit => 'Today\'s Profit';

  @override
  String get todaysLoss => 'Today\'s Loss';

  @override
  String get noBillsToday => 'No bills yet today';

  @override
  String get voiceBill => 'Voice Bill';

  @override
  String get collectionsLabel => 'Collections';

  @override
  String get moneyAtGlanceLabel => 'Account Summary';

  @override
  String get viewLedgerLabel => 'View Ledger';

  @override
  String get youllGetLabel => 'You\'ll Get';

  @override
  String get toCollectLabel => 'To Receive';

  @override
  String get youllGiveLabel => 'You\'ll Give';

  @override
  String get toPayLabel => 'To Pay';

  @override
  String get netBalanceLabel => 'Net Balance';

  @override
  String get outstandingLabel => 'Due Amount';

  @override
  String get inAdvanceLabel => 'In Advance';

  @override
  String get upgradeToProTitle => 'Upgrade to Vaani Pro';

  @override
  String get upgradeToProSubtitle =>
      'Get advanced reports, payment reminders, WhatsApp sharing and more.';

  @override
  String get viewPlansLabel => 'View Plans';

  @override
  String get homeViewBenefits => 'View Benefits';

  @override
  String get homeUpgradeNow => 'Upgrade Now';

  @override
  String get homeRenewPlan => 'Renew Plan';

  @override
  String get homePlanEndingSoon => 'Subscription ending soon';

  @override
  String get homePlanExpired => 'Subscription expired';

  @override
  String homePlanTimeRemaining(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days remaining',
      one: '1 day remaining',
    );
    return '$_temp0';
  }

  @override
  String get noRecentActivityYet => 'No recent activity yet';

  @override
  String get activityPaymentReceived => 'Payment received';

  @override
  String get activityBillCreated => 'Bill created';

  @override
  String get activityCreditGiven => 'Credit given';

  @override
  String get activityPaymentMade => 'Payment made';

  @override
  String get addItem => 'Add Item';

  @override
  String get sevenDayRevenue => '7-Day Revenue';

  @override
  String get viewReports => 'View Reports';

  @override
  String lowStockBadge(String count) {
    return '$count low';
  }

  @override
  String get searchItemsHint => 'Search items, SKU, barcode...';

  @override
  String get sortNameAZ => 'Name A–Z';

  @override
  String get sortNameZA => 'Name Z–A';

  @override
  String get sortStockLowHigh => 'Stock Low–High';

  @override
  String get sortStockHighLow => 'Stock High–Low';

  @override
  String get sortRecentlyAdded => 'Recently Added';

  @override
  String itemsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count Items',
      one: '$count Item',
    );
    return '$_temp0';
  }

  @override
  String get filterByStock => 'Filter by Stock';

  @override
  String get allItems => 'All Items';

  @override
  String get lowStock => 'Low Stock';

  @override
  String get outOfStock => 'Out of Stock';

  @override
  String get deleteItem => 'Delete Item';

  @override
  String deleteItemConfirm(String name) {
    return 'Delete \"$name\"? This cannot be undone.';
  }

  @override
  String noItemsMatch(String query) {
    return 'No items match \"$query\"';
  }

  @override
  String get noItemsYet => 'No items yet';

  @override
  String get addFirstItemHint => 'Add your first item to get started';

  @override
  String get noItemsInCategory => 'No items in this category';

  @override
  String get noItemsInCategoryHint =>
      'Pick this category when you add or edit an item';

  @override
  String get inStock => 'In Stock';

  @override
  String get lowLabel => 'Low';

  @override
  String get outLabel => 'Out';

  @override
  String marginPercent(String percent) {
    return '$percent% margin';
  }

  @override
  String get viewDetails => 'View Details';

  @override
  String get addStock => 'Add Stock';

  @override
  String get removeStockLabel => 'Remove Stock';

  @override
  String get reasonLabel => 'Reason';

  @override
  String get noteOptionalLabel => 'Note (optional)';

  @override
  String get stockHistory => 'Stock History';

  @override
  String get retryLabel => 'Retry';

  @override
  String get overviewTabLabel => 'Overview';

  @override
  String get transactionsTabLabel => 'Transactions';

  @override
  String get pricingTabLabel => 'Pricing';

  @override
  String get detailsTabLabel => 'Details';

  @override
  String get goodStockLabel => 'Good Stock';

  @override
  String get priceInformationLabel => 'Price Information';

  @override
  String get taxInformationLabel => 'Tax Information';

  @override
  String get recentActivityLabel => 'Recent Activity';

  @override
  String get noRecentActivity => 'No recent activity';

  @override
  String get noRecentActivitySubtitle =>
      'Add or adjust stock to see activity here.';

  @override
  String get unableToLoadItem => 'Unable to load item';

  @override
  String get pleaseTryAgain => 'Please try again.';

  @override
  String get filterAllTransactions => 'All Transactions';

  @override
  String get filterPurchases => 'Purchases';

  @override
  String get filterSales => 'Sales';

  @override
  String get filterAdjustments => 'Adjustments';

  @override
  String get copiedToClipboard => 'Copied to clipboard';

  @override
  String get noStockHistoryYet => 'No stock movements yet';

  @override
  String get serviceNoStockHint => 'Services don\'t carry stock';

  @override
  String get billingHistoryLabel => 'Billing History';

  @override
  String get stockMovementSale => 'Sale';

  @override
  String get stockMovementStockIn => 'Stock In';

  @override
  String get stockMovementDamaged => 'Damaged';

  @override
  String get stockMovementReturnIn => 'Return In';

  @override
  String get stockMovementReturnOut => 'Return Out';

  @override
  String get stockMovementVoided => 'Voided Bill';

  @override
  String get stockMovementAdjustment => 'Adjustment';

  @override
  String billNumberRef(String id) {
    return 'Bill #$id';
  }

  @override
  String currentStock(String count) {
    return 'Current stock: $count units';
  }

  @override
  String get unitsToAdd => 'Units to add';

  @override
  String get adjustStock => 'Adjust Stock';

  @override
  String get unitsToRemoveAdjust => 'Units to remove / adjust';

  @override
  String get confirmAdjustment => 'Confirm Adjustment';

  @override
  String removeItemConfirm(String name) {
    return 'Remove \"$name\" from inventory? This cannot be undone.';
  }

  @override
  String get itemNotFound => 'Item not found.';

  @override
  String get sellingPrice => 'Selling Price';

  @override
  String get costPrice => 'Cost Price';

  @override
  String get profitMargin => 'Profit Margin';

  @override
  String get gstRate => 'GST Rate';

  @override
  String get stockLevel => 'Current Stock';

  @override
  String get unitsLabel => 'units';

  @override
  String reorderAt(String count) {
    return 'Reorder at $count units';
  }

  @override
  String stockValue(String value) {
    return 'Stock value: $value';
  }

  @override
  String get itemDetails => 'Item Details';

  @override
  String get skuCode => 'SKU / Code';

  @override
  String get reorderLevel => 'Reorder Level';

  @override
  String get addedOn => 'Added On';

  @override
  String get lastUpdated => 'Last Updated';

  @override
  String get voiceAliases => 'Voice Aliases';

  @override
  String get adjust => 'Adjust';

  @override
  String get editItem => 'Edit Item';

  @override
  String get chooseFromGallery => 'Choose from Gallery';

  @override
  String get takeAPhoto => 'Take a Photo';

  @override
  String get removeImage => 'Remove Image';

  @override
  String get tapToChangeImage => 'Tap to change image';

  @override
  String get addItemImage => 'Add item image';

  @override
  String get itemName => 'Item Name *';

  @override
  String get itemTypeLabel => 'Item Type';

  @override
  String get itemTypeProduct => 'Product';

  @override
  String get itemTypeService => 'Service';

  @override
  String get trackInventoryLabel => 'Track Inventory';

  @override
  String get trackInventoryHint =>
      'Stock is validated and deducted on every bill';

  @override
  String get trackInventoryOffHint =>
      'No stock to track — bills for this item never touch inventory';

  @override
  String get skuPhoneCode => 'SKU / Internal Code';

  @override
  String get costPriceCurrency => 'Cost Price (₹)';

  @override
  String get sellingPriceCurrency => 'Selling Price (₹) *';

  @override
  String get mrpCurrency => 'MRP (₹)';

  @override
  String get descriptionLabel => 'Description';

  @override
  String get noDescriptionAdded => 'No description added';

  @override
  String get mustBeGreaterThanZero => 'Must be > 0';

  @override
  String get stockQuantity => 'Stock Quantity';

  @override
  String get stockQuantityRequiredError => 'Enter a quantity greater than 0.';

  @override
  String get stockExceedsAvailableError =>
      'Cannot remove more than the current stock.';

  @override
  String get aliasesLabel => 'Aliases (comma-separated)';

  @override
  String get updateItem => 'Update Item';

  @override
  String get saveItem => 'Save Item';

  @override
  String get itemUpdated => 'Item updated';

  @override
  String get itemAdded => 'Item added';

  @override
  String get continueLabel => 'Continue';

  @override
  String get backLabel => 'Back';

  @override
  String get basicDetailsStepLabel => 'Basic Details';

  @override
  String get inventoryStepLabel => 'Inventory';

  @override
  String get reviewStepLabel => 'Review';

  @override
  String get moreOptionsLabel => 'More Options (Optional)';

  @override
  String get additionalInfoLabel => 'Additional Information';

  @override
  String get initialStockLabel => 'Initial Stock';

  @override
  String get pricingSummaryLabel => 'Pricing Summary';

  @override
  String get inventorySummaryLabel => 'Inventory Summary';

  @override
  String lowStockAlertHint(String count) {
    return 'You\'ll get a low stock alert when stock drops to $count units.';
  }

  @override
  String get serviceNoInventoryHint =>
      'Inventory tracking is not required for services.';

  @override
  String get itemNameRequiredError => 'Item name is required.';

  @override
  String get sellingPriceInvalidError =>
      'Selling price must be greater than 0.';

  @override
  String get initialStockNegativeError => 'Initial stock cannot be negative.';

  @override
  String get reorderLevelNegativeError => 'Reorder level cannot be negative.';

  @override
  String get yesLabel => 'Yes';

  @override
  String get noLabel => 'No';

  @override
  String get barcode => 'Barcode';

  @override
  String get scanBarcode => 'Scan Barcode';

  @override
  String get generateBarcode => 'Generate Barcode';

  @override
  String get removeBarcode => 'Remove Barcode';

  @override
  String get barcodePreview => 'Barcode Preview';

  @override
  String get printBarcode => 'Print Barcode';

  @override
  String get printing => 'Printing…';

  @override
  String get previewPrint => 'Preview & Print';

  @override
  String get noBarcodeAssigned => 'No barcode assigned.';

  @override
  String get barcodeNotRegistered => 'Barcode not registered.';

  @override
  String get duplicateBarcodeError =>
      'Barcode already in use. Please use a unique barcode.';

  @override
  String get searchItemsByNameHint => 'Search items by name, SKU or barcode...';

  @override
  String get gridView => 'Grid';

  @override
  String get listView => 'List';

  @override
  String get cartEmpty => 'Cart is empty';

  @override
  String get clearCart => 'Clear Cart';

  @override
  String get removeAllItemsConfirm => 'Remove all items from cart?';

  @override
  String get addDiscount => 'Add Discount';

  @override
  String taxLabel(String amount) {
    return 'Tax: $amount';
  }

  @override
  String get editTaxLabel => 'Edit Tax';

  @override
  String youSave(String amount) {
    return 'You save $amount';
  }

  @override
  String payAmount(String amount) {
    return 'Pay $amount';
  }

  @override
  String get selectCustomer => 'Select Customer';

  @override
  String get percentageOption => 'Percentage (%)';

  @override
  String get flatAmountOption => 'Flat Amount (₹)';

  @override
  String get listeningTapToStop => 'Listening... tap to stop';

  @override
  String get micUnavailable => 'Microphone unavailable';

  @override
  String addItemsToCart(String count) {
    return 'Add $count item(s) to Cart';
  }

  @override
  String get speakAgain => 'Speak again';

  @override
  String get recognizedText => 'Recognized Text';

  @override
  String itemsFoundCount(String count) {
    return 'Items Found ($count)';
  }

  @override
  String addedToCartCount(String count) {
    return '$count items added to cart';
  }

  @override
  String get notFoundSuffix => '(Not found)';

  @override
  String get addToCart => 'Add to Cart';

  @override
  String get voiceBillingTitle => 'Voice Billing';

  @override
  String get walkInCustomerLabel => 'Walk-in Customer';

  @override
  String get addCustomer => 'Add Customer';

  @override
  String get pickFromContacts => 'Pick from Contacts';

  @override
  String get addNewCustomer => 'Add New Customer';

  @override
  String get editCustomer => 'Edit Customer';

  @override
  String get email => 'Email';

  @override
  String get addCustomerImage => 'Add customer photo';

  @override
  String get customerUpdated => 'Customer updated';

  @override
  String get customerFilterAll => 'All';

  @override
  String get customerFilterRegular => 'Regular';

  @override
  String get customerFilterNew => 'New';

  @override
  String get customerFilterInactive => 'Inactive';

  @override
  String get customersSubtitle => 'Manage your customer ledger';

  @override
  String get totalDueLabel => 'Total Due';

  @override
  String get totalAdvanceLabel => 'Total Advance';

  @override
  String customersCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count customers',
      one: '1 customer',
    );
    return '$_temp0';
  }

  @override
  String get searchNameOrPhoneHint => 'Search by name or phone number...';

  @override
  String get ledgerFilterWithDue => 'With Due';

  @override
  String get ledgerFilterWithAdvance => 'With Advance';

  @override
  String get ledgerFilterSettled => 'Settled';

  @override
  String get sortRecent => 'Recent';

  @override
  String get sortOldest => 'Oldest';

  @override
  String get sortHighestDue => 'Highest Due';

  @override
  String get sortHighestAdvance => 'Highest Advance';

  @override
  String get sortLabel => 'Sort';

  @override
  String allCustomersHeading(int count) {
    return 'All Customers ($count)';
  }

  @override
  String get advanceLabel => 'Advance';

  @override
  String get advanceAmountLabel => 'Advance Amount';

  @override
  String get customerBalanceLabel => 'Customer Balance';

  @override
  String get currentDueLabel => 'Current Due';

  @override
  String get addLabel => 'Add';

  @override
  String get noCustomersFound => 'No customers found';

  @override
  String get billsSubtitle => 'View and manage your bills';

  @override
  String get thisMonth => 'This Month';

  @override
  String get resetFilters => 'Reset filters';

  @override
  String get noPurchasesYet => 'No purchases yet';

  @override
  String get previousDue => 'Previous Due';

  @override
  String get previousDueInfo => 'Unpaid amount from previous bills';

  @override
  String get totalPayableLabel => 'Total Payable';

  @override
  String get receiveAmount => 'Receive Amount';

  @override
  String get remainingDue => 'Remaining Due';

  @override
  String get advanceBalance => 'Advance Balance';

  @override
  String applyAdvance(String amount) {
    return 'Apply advance balance ($amount)';
  }

  @override
  String get advanceApplied => 'Advance Applied';

  @override
  String get netDue => 'Net Bill';

  @override
  String get previousDueReduced => 'Previous Due Reduced';

  @override
  String get addedToAdvance => 'Added to Advance';

  @override
  String get newAdvanceBalance => 'New Advance Balance';

  @override
  String get totalAmount => 'Total Amount';

  @override
  String get currentBill => 'Current Bill';

  @override
  String get received => 'Received';

  @override
  String get paymentMethod => 'Payment Method';

  @override
  String get partialPaymentRequiresCustomer =>
      'Partial payment requires a customer.';

  @override
  String get collectPayment => 'Collect Payment';

  @override
  String get depositAsAdvance => 'Deposit as Advance';

  @override
  String get collectAgainstDues => 'Collect Against Dues';

  @override
  String get amount => 'Amount';

  @override
  String get paymentRecorded => 'Payment Recorded!';

  @override
  String confirmPayment(String amount) {
    return 'Confirm · $amount';
  }

  @override
  String get enterValidAmount => 'Please enter a valid amount';

  @override
  String get balanceSummary => 'Balance Summary';

  @override
  String get unpaidInvoicesLabel => 'Unpaid Bills';

  @override
  String get due => 'Due';

  @override
  String get partialPaid => 'Partial';

  @override
  String get unpaid => 'Unpaid';

  @override
  String get billGenerated => 'Bill Generated!';

  @override
  String generateBill(String amount) {
    return 'Generate Bill · $amount';
  }

  @override
  String get searchCustomerHint => 'Search customer...';

  @override
  String get noCustomersFoundInSearch => 'No customers found';

  @override
  String dueAmount(String amount) {
    return 'Due $amount';
  }

  @override
  String get cartEmptySnack => 'Cart is empty';

  @override
  String failedToGenerateBill(String error) {
    return 'Failed to generate bill: $error';
  }

  @override
  String get enterPaymentSplitAmounts => 'Enter payment split amounts';

  @override
  String splitTotalMismatch(String amount) {
    return 'Split total mismatch by $amount';
  }

  @override
  String get invalidBillAmount => 'Invalid bill amount';

  @override
  String get receivedAmountNegative => 'Received amount cannot be negative';

  @override
  String get searchByCustomerHint => 'Search by customer or invoice #';

  @override
  String get noMatchingBills => 'No matching bills';

  @override
  String get noBillsYet => 'No bills yet';

  @override
  String billsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count Bills',
      one: '1 Bill',
    );
    return '$_temp0';
  }

  @override
  String get billDetail => 'Bill Detail';

  @override
  String get summary => 'Summary';

  @override
  String get billNotFound => 'Bill not found';

  @override
  String get invoicePreview => 'Invoice Preview';

  @override
  String get paidStatus => 'PAID';

  @override
  String get invoiceNumber => 'Invoice #';

  @override
  String get itemHeader => 'Item';

  @override
  String get qtyHeader => 'Qty';

  @override
  String get priceHeader => 'Price';

  @override
  String get totalHeader => 'Total';

  @override
  String get grandTotal => 'Grand Total';

  @override
  String get scanToPay => 'Scan to Pay';

  @override
  String get addUpiIdHint =>
      'Add your UPI ID in Shop Settings to show a QR code here.';

  @override
  String get thankYouShopping => 'Thank you for shopping! 🙏';

  @override
  String get generatedByVaani => 'Generated by Vaani — AI Store Manager';

  @override
  String get confirmSaveInvoice => 'Confirm & Save Invoice';

  @override
  String amountLabel(String amount) {
    return 'Amount: $amount';
  }

  @override
  String get periodToday => 'Today';

  @override
  String get periodThisWeek => 'This Week';

  @override
  String get periodThisMonth => 'This Month';

  @override
  String get periodThisYear => 'This Year';

  @override
  String get periodCustomRange => 'Custom Range';

  @override
  String get totalSales => 'Total Sales';

  @override
  String get totalProfit => 'Total Profit';

  @override
  String get totalBills => 'Total Bills';

  @override
  String get itemsSold => 'Items Sold';

  @override
  String get salesOverview => 'Sales Overview';

  @override
  String get topItems => 'Top Items';

  @override
  String get tabOverview => 'Overview';

  @override
  String get tabSales => 'Sales';

  @override
  String get tabItems => 'Items';

  @override
  String get tabPayments => 'Payments';

  @override
  String get tabCustomers => 'Customers';

  @override
  String get tabInsights => 'Insights';

  @override
  String get salesSummaryLabel => 'Sales Summary';

  @override
  String get averageBillValueLabel => 'Average Bill Value';

  @override
  String get pendingAmountLabel => 'Pending Amount';

  @override
  String get amountToCollectLabel => 'Amount To Collect';

  @override
  String get salesTrendLabel => 'Sales Trend';

  @override
  String get dailySalesLabel => 'Daily Sales';

  @override
  String get yesterdayLabel => 'Yesterday';

  @override
  String get salesByCategoryLabel => 'Sales by Category';

  @override
  String get lowStockItemsLabel => 'Low Stock Items';

  @override
  String get paymentSummaryLabel => 'Payment Summary';

  @override
  String get collectionVsPendingLabel => 'Collection vs Pending';

  @override
  String get collectedLabel => 'Collected';

  @override
  String get recentPaymentsLabel => 'Recent Payments';

  @override
  String get customerSummaryLabel => 'Customer Summary';

  @override
  String get totalCustomersLabel => 'Total Customers';

  @override
  String get customersWithDuesLabel => 'Customers With Dues';

  @override
  String get totalDuesLabel => 'Total Dues';

  @override
  String get topCustomersBySalesLabel => 'Top Customers by Sales';

  @override
  String get topCustomersByDueLabel => 'Top Customers by Due Amount';

  @override
  String insightSalesIncreased(String percent) {
    return 'Sales increased by $percent% compared with the previous period.';
  }

  @override
  String insightSalesDecreased(String percent) {
    return 'Sales decreased by $percent% compared with the previous period.';
  }

  @override
  String insightTopItem(String name) {
    return '$name generated the highest sales.';
  }

  @override
  String insightAvgBillValue(String amount) {
    return 'Average bill value is $amount.';
  }

  @override
  String insightBillCount(String count) {
    return '$count bills were created during this period.';
  }

  @override
  String insightPending(String amount) {
    return '$amount is still pending from customers.';
  }

  @override
  String insightTopCategory(String category) {
    return 'The highest-selling category is $category.';
  }

  @override
  String get noInsightsYet => 'Not enough data yet for insights.';

  @override
  String get noSalesYet => 'No sales yet';

  @override
  String get noItemSalesYet => 'No item sales data';

  @override
  String get noPaymentsRecordedYet => 'No payments recorded';

  @override
  String get noCustomerDuesYet => 'No customer dues';

  @override
  String get categoryNotFound => 'Category not found';

  @override
  String get createCategory => 'Create Category';

  @override
  String get categoryNameHint => 'Enter category name';

  @override
  String get categoryCreated => 'Category created';

  @override
  String get selectCategory => 'Select or create a category';

  @override
  String get noCategoriesYet => 'No categories yet';

  @override
  String get searchCustomersHint => 'Search customers...';

  @override
  String get nameRequired => 'Name *';

  @override
  String get noCustomersYet => 'No customers yet';

  @override
  String get totalPurchases => 'Total Purchases';

  @override
  String get totalBusiness => 'Total Sales';

  @override
  String get recentInvoices => 'Recent Invoices';

  @override
  String get allInvoices => 'All Invoices';

  @override
  String get customerNotFound => 'Customer not found';

  @override
  String lastVisit(String date) {
    return 'Last visit: $date';
  }

  @override
  String get overview => 'Overview';

  @override
  String get paymentHistory => 'Payment History';

  @override
  String get ledger => 'Ledger';

  @override
  String get noInvoicesYet => 'No invoices yet';

  @override
  String get noPaymentHistoryYet => 'No payment history';

  @override
  String get noLedgerEntriesYet => 'No ledger entries yet';

  @override
  String get billPayment => 'Bill Payment';

  @override
  String get advanceUsed => 'Advance Used';

  @override
  String get dueCollectedLabel => 'Due Collected';

  @override
  String get newDueLabel => 'New Due';

  @override
  String get advanceDeposit => 'Advance Deposit';

  @override
  String get billDue => 'Bill Due';

  @override
  String get billVoided => 'Bill Voided';

  @override
  String get creditGiven => 'Credit Given';

  @override
  String get giveCredit => 'Give Credit';

  @override
  String get giveCreditTo => 'Give credit to';

  @override
  String get reasonOptional => 'Reason (optional)';

  @override
  String get reasonHint => 'e.g. goods on credit, cash loan';

  @override
  String get creditRecorded => 'Credit Recorded!';

  @override
  String get youGave => 'You Gave';

  @override
  String get youGot => 'You Got';

  @override
  String get balance => 'Balance';

  @override
  String get poweredByVaani => 'Powered by Vaani';

  @override
  String get askAnythingHint => 'Ask anything about your store...';

  @override
  String aiGreeting(String name) {
    return '👋 Hello, $name! I\'m Vaani AI, your personal store manager.\n\nAsk me anything about your business — sales, profits, stock, customers.';
  }

  @override
  String get aiSuggestionTopSeller => 'What sold most today?';

  @override
  String get aiSuggestionRestock => 'What should I restock?';

  @override
  String get aiSuggestionProfit => 'What\'s my profit today?';

  @override
  String get aiSuggestionBillCount => 'How many bills today?';

  @override
  String get aiSuggestionBestCustomer => 'Best customer this month?';

  @override
  String get aiSuggestionWeekSales => 'This week sales?';

  @override
  String get account => 'Account';

  @override
  String get myProfile => 'My Profile';

  @override
  String get viewEditStoreDetails => 'View and edit your store details';

  @override
  String get changeMobileNumber => 'Change Mobile Number';

  @override
  String get updateLoginPhoneHint => 'Update your login phone number';

  @override
  String get business => 'Business';

  @override
  String get gstTaxes => 'GST & Taxes';

  @override
  String get configureTaxHint => 'Configure tax settings';

  @override
  String get shopDetails => 'Shop Details';

  @override
  String get updateShopHint => 'Update shop name and address';

  @override
  String get data => 'Data';

  @override
  String get backupRestore => 'Backup & Restore';

  @override
  String get exportImportHint => 'Export or import your data';

  @override
  String get exportData => 'Export Data';

  @override
  String get shareInvoicesCsv => 'Share invoices as CSV';

  @override
  String get chooseTheme => 'Choose Theme';

  @override
  String get themeDark => 'Dark';

  @override
  String get themeLight => 'Light';

  @override
  String get themeSystem => 'System Default';

  @override
  String get chooseLanguage => 'Choose Language';

  @override
  String get accountActions => 'Account Actions';

  @override
  String get logoutConfirm => 'Are you sure you want to log out?';

  @override
  String appFooter(String version) {
    return 'Vaani AI Store Manager v$version\n© 2024 Vaani Technologies';
  }

  @override
  String exportFailed(String error) {
    return 'Export failed: $error';
  }

  @override
  String get createBackup => 'Create Backup';

  @override
  String get backupHint => 'Save a copy of your database to device storage.';

  @override
  String get creating => 'Creating...';

  @override
  String get backupFiles => 'Backup Files';

  @override
  String get noBackupsFound => 'No backups found';

  @override
  String get restoreWarning =>
      '⚠️ Restoring will replace all current data. This cannot be undone.';

  @override
  String get selectBackupFile => 'Select Backup File';

  @override
  String get selectBackupFileSnack => 'Select a backup file to restore';

  @override
  String backupCreated(String fileName) {
    return 'Backup created: $fileName';
  }

  @override
  String backupFailed(String error) {
    return 'Backup failed: $error';
  }

  @override
  String get noProfileFound => 'No profile found.';

  @override
  String get contact => 'Contact';

  @override
  String get mobile => 'Mobile';

  @override
  String get businessDetails => 'Business Details';

  @override
  String get shopName => 'Shop Name';

  @override
  String get ownerName => 'Owner Name';

  @override
  String get gstNumber => 'GST Number';

  @override
  String get taxSettings => 'Tax Settings';

  @override
  String get editProfile => 'Edit Profile';

  @override
  String get deleteAccount => 'Delete Account';

  @override
  String get deleteAccountWarning =>
      'This will permanently delete your account and all store data. This action cannot be undone.';

  @override
  String get logoutConfirmLong =>
      'Are you sure you want to log out of your account?';

  @override
  String get shopInformation => 'Shop Information';

  @override
  String get legal => 'Legal';

  @override
  String get paymentQr => 'Payment & QR';

  @override
  String get gstNumberOptional => 'GST Number (optional)';

  @override
  String get upiIdOptional => 'UPI ID (optional)';

  @override
  String get upiIdHint =>
      'Your UPI ID will appear as a scannable QR on invoices when payment mode is UPI.';

  @override
  String get gstEnabled => 'GST Enabled';

  @override
  String get applyGstHint => 'Apply GST to invoices';

  @override
  String get defaultGstRate => 'Default GST Rate';

  @override
  String get saveChanges => 'Save Changes';

  @override
  String get profileUpdatedSuccess => 'Profile updated successfully';

  @override
  String failedToSave(String error) {
    return 'Failed to save: $error';
  }

  @override
  String get ownerNameHint => 'Enter owner name';

  @override
  String get shopNameHint => 'Enter shop name (min 2 chars)';

  @override
  String get addressOptionalLabel => 'Address (optional)';

  @override
  String couldNotPickImage(String error) {
    return 'Could not pick image: $error';
  }

  @override
  String get enterNewMobileNumber => 'Enter New Mobile Number';

  @override
  String get otpVerificationHint =>
      'We will send a verification code to confirm your new number.';

  @override
  String get newMobileNumber => 'New Mobile Number';

  @override
  String get enter10DigitNumber => 'Enter 10-digit number';

  @override
  String get sendOtp => 'Send OTP';

  @override
  String get verifyNewNumber => 'Verify Your New Number';

  @override
  String otpSentTo(String phone) {
    return 'Enter the 6-digit OTP sent to +91 $phone';
  }

  @override
  String get enterOtp => 'Enter OTP';

  @override
  String get changeNumber => 'Change Number';

  @override
  String resendIn(String seconds) {
    return 'Resend in ${seconds}s';
  }

  @override
  String get resendOtp => 'Resend OTP';

  @override
  String get verifyUpdate => 'Verify & Update';

  @override
  String get mobileUpdatedSuccess => 'Mobile number updated successfully';

  @override
  String get stepNewNumber => 'New Number';

  @override
  String get stepVerifyOtp => 'Verify OTP';

  @override
  String get enterMobileNumberValidator => 'Enter mobile number';

  @override
  String get enterValidIndianMobile => 'Enter a valid Indian mobile number';

  @override
  String get enter6DigitOtp => 'Enter the 6-digit OTP';

  @override
  String get incorrectOtp => 'Incorrect or expired OTP. Please try again.';

  @override
  String otpSentToNumber(String phone) {
    return 'OTP sent to +91 $phone';
  }

  @override
  String errorGeneric(String error) {
    return 'Error: $error';
  }

  @override
  String get welcomeBack => 'Welcome Back';

  @override
  String get enterOtpSentHint => 'Enter the OTP sent to your number';

  @override
  String get signInHint => 'Sign in to manage your store';

  @override
  String get mobileNumber => 'Mobile Number';

  @override
  String get verifyLogin => 'Verify & Login';

  @override
  String get termsPrivacyNotice =>
      'By continuing, you agree to our Terms of Service\nand Privacy Policy.';

  @override
  String loginError(String error) {
    return 'Login error: $error';
  }

  @override
  String get onboardTitle1 => 'Voice Billing';

  @override
  String get onboardSubtitle1 =>
      'Just speak item names to add them to cart instantly. Bill 10x faster.';

  @override
  String get onboardTitle2 => 'Smart Inventory';

  @override
  String get onboardSubtitle2 =>
      'Stock auto-deducts on every sale. Get alerts before you run out.';

  @override
  String get onboardTitle3 => 'Business Reports';

  @override
  String get onboardSubtitle3 =>
      'Know your daily profit, top items, and best customers at a glance.';

  @override
  String get onboardTitle4 => 'Works Offline';

  @override
  String get onboardSubtitle4 =>
      'No internet? No problem. Vaani works completely offline, always.';

  @override
  String get getStarted => 'Get Started';

  @override
  String get setupYourShop => 'Setup Your Shop';

  @override
  String get enterShopDetailsHint => 'Enter your shop details';

  @override
  String get shopNameRequired => 'Shop Name *';

  @override
  String get ownerNameRequired => 'Owner Name *';

  @override
  String get gstNumberOptionalCaps => 'GST Number (Optional)';

  @override
  String get addressOptionalCaps => 'Address (Optional)';

  @override
  String get saveContinue => 'Save & Continue';

  @override
  String get markAllRead => 'Mark all read';

  @override
  String get noNotifications => 'No notifications';

  @override
  String get helpComingSoon => 'Help & Support — coming soon!';

  @override
  String get myShopFallback => 'My Shop';

  @override
  String get greetingMorning => 'Good Morning';

  @override
  String get greetingAfternoon => 'Good Afternoon';

  @override
  String get greetingEvening => 'Good Evening';

  @override
  String get greetingFallbackName => 'there';

  @override
  String get homeSubtitleFallback => 'Here\'s what\'s happening today.';

  @override
  String get categorySoftDrinks => 'Soft Drinks';

  @override
  String get categorySnacks => 'Snacks';

  @override
  String get categoryDairy => 'Dairy';

  @override
  String get categoryChocolates => 'Chocolates';

  @override
  String get categoryBiscuits => 'Biscuits';

  @override
  String get categoryNoodles => 'Noodles';

  @override
  String get categoryChips => 'Chips';

  @override
  String get categoryPersonalCare => 'Personal Care';

  @override
  String get categoryStationery => 'Stationery';

  @override
  String get categoryCleaningItems => 'Cleaning Items';

  @override
  String get categoryGrocery => 'Grocery';

  @override
  String get categoryOthers => 'Others';

  @override
  String qtyLabel(String count) {
    return '$count qty';
  }

  @override
  String get uncategorized => 'Uncategorized';

  @override
  String get itemDeleted => 'Item deleted';

  @override
  String itemCountLabel(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '$count item',
    );
    return '$_temp0';
  }

  @override
  String unitCountLabel(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count units',
      one: '1 unit',
    );
    return '$_temp0';
  }

  @override
  String get outOfStockBadge => 'Out of Stock';

  @override
  String inStockQty(String count) {
    return 'In Stock · $count';
  }

  @override
  String qtyColon(String count) {
    return 'Qty: $count';
  }

  @override
  String notFoundParen(String name) {
    return '$name (not found)';
  }

  @override
  String get clearCartTooltip => 'Clear cart';

  @override
  String pdfInvoiceLabel(String number) {
    return 'Invoice: $number';
  }

  @override
  String pdfCustomerLabel(String name) {
    return 'Customer: $name';
  }

  @override
  String pdfPaymentLabel(String mode) {
    return 'Payment: $mode';
  }

  @override
  String pdfGstinLabel(String number) {
    return 'GSTIN: $number';
  }

  @override
  String get rateHeader => 'Rate';

  @override
  String get paymentSplitLabel => 'Payment Split:';

  @override
  String get scanToPayUpi => 'Scan to Pay via UPI';

  @override
  String needMoreOrLess(String amount, String direction) {
    return 'Need $amount $direction';
  }

  @override
  String get more => 'more';

  @override
  String get less => 'less';

  @override
  String get shopFallback => 'Shop';

  @override
  String get listeningEllipsis => 'Listening...';

  @override
  String get addedLabel => 'Added';

  @override
  String yesterdayAt(String time) {
    return 'Yesterday · $time';
  }

  @override
  String get printShare => 'Print / Share';

  @override
  String gstColonLabel(String number) {
    return 'GST: $number';
  }

  @override
  String unitsSoldSummary(String qty, String revenue) {
    return '$qty units • $revenue';
  }

  @override
  String pcsCount(String count) {
    return '$count pcs';
  }

  @override
  String billsCountLabel(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count Bills',
      one: '1 Bill',
    );
    return '$_temp0';
  }

  @override
  String gstEnabledPercent(String rate) {
    return 'Enabled ($rate%)';
  }

  @override
  String get tapToChangeLogo => 'Tap to change logo';

  @override
  String resendOtpIn(String seconds) {
    return 'Resend OTP in ${seconds}s';
  }

  @override
  String get team => 'Team';

  @override
  String get manageMembers => 'Manage Members';

  @override
  String get inviteMember => 'Invite Member';

  @override
  String get phoneNumberLabel => 'Phone number';

  @override
  String get roleLabel => 'Role';

  @override
  String get sendInvite => 'Send Invite';

  @override
  String get changeRole => 'Change Role';

  @override
  String get removeMemberTitle => 'Remove Member';

  @override
  String removeMemberConfirm(String name) {
    return 'Remove $name from this business?';
  }

  @override
  String get leaveBusinessTitle => 'Leave Business';

  @override
  String get leaveBusinessConfirm =>
      'Are you sure you want to leave this business?';

  @override
  String get leave => 'Leave';

  @override
  String get leaveThisBusiness => 'Leave this business';

  @override
  String get noUserSessionMessage =>
      'Log out and log back in to enable member management.';

  @override
  String get retry => 'Retry';

  @override
  String get invalidPhoneNumber => 'Enter a valid 10-digit phone number';

  @override
  String get invitationSent => 'Invitation sent';

  @override
  String get joinBusinessTitle => 'Join a Business';

  @override
  String get noInvitationsFound => 'No pending invitations found.';

  @override
  String roleValue(String role) {
    return 'Role: $role';
  }

  @override
  String get reject => 'Reject';

  @override
  String get join => 'Join';

  @override
  String get createBusinessInstead => 'Create a new business instead';

  @override
  String get joinedSyncPending =>
      'Joined — couldn\'t reach the server to pull shop data yet, will retry automatically.';

  @override
  String get selectBusinessTitle => 'Select a Business';

  @override
  String get selectBusinessSubtitle =>
      'You belong to more than one business. Pick one to continue.';

  @override
  String get errGeneric => 'Something went wrong. Please try again.';

  @override
  String get errNetwork =>
      'No internet connection. Your work is saved on this phone.';

  @override
  String get errTimeout => 'The server is taking too long. Please try again.';

  @override
  String get errNotLinked =>
      'This phone isn\'t connected to your cloud account yet. Log out and log in again to connect.';

  @override
  String get errServer =>
      'The server couldn\'t complete this. Please try again in a moment.';

  @override
  String get emptyStateAction => 'Get started';

  @override
  String get statusPaid => 'Paid';

  @override
  String get statusDue => 'Due';

  @override
  String get statusCancelled => 'Cancelled';

  @override
  String get statusPartReturned => 'Part returned';

  @override
  String get speakNav => 'Speak';

  @override
  String get speakBillAction => 'Speak Bill';

  @override
  String get helpSupport => 'Help & Support';

  @override
  String get openProfileTooltip => 'Open profile and settings';

  @override
  String get notificationsTooltip => 'Notifications';

  @override
  String get homeRecentBillsTitle => 'Recent bills';

  @override
  String get homeNoRecentBills =>
      'No bills yet. Tap New Bill to make your first one.';

  @override
  String get navBills => 'Bills';

  @override
  String get homeQuickAddItemHint => 'Add a product or service';

  @override
  String get homeQuickReportsHint => 'Sales and profit';

  @override
  String get homeQuickAiHint => 'Ask Vaani';

  @override
  String upgradeToUnlock(String module) {
    return 'Upgrade your plan to unlock $module';
  }

  @override
  String get profileSectionSubscription => 'Subscription';

  @override
  String get profileSectionApp => 'App';

  @override
  String get printerManagement => 'Printer Management';

  @override
  String get helpComingSoonShort => 'Help & Support is coming soon.';

  @override
  String get homeHeroTagline => 'Every small business, a big flight';

  @override
  String get addToBill => 'Add';

  @override
  String qtyIncreaseLabel(String name) {
    return 'Increase quantity of $name';
  }

  @override
  String qtyDecreaseLabel(String name) {
    return 'Decrease quantity of $name';
  }

  @override
  String get leaveBillTitle => 'Leave this bill?';

  @override
  String leaveBillBody(int count) {
    return 'This bill has $count item(s) that are not saved yet. Your items stay in the cart so you can come back, or you can discard the bill.';
  }

  @override
  String get leaveBillStay => 'Keep editing';

  @override
  String get leaveBillKeep => 'Leave, keep items';

  @override
  String get leaveBillDiscard => 'Discard bill';

  @override
  String get cartTotalLabel => 'Total';

  @override
  String cartTitleCount(int count) {
    return 'Cart ($count)';
  }

  @override
  String get cartTapPriceHint => 'Edit price here';

  @override
  String get doneAction => 'Done';

  @override
  String stockOnlyLimit(String count, String name) {
    return 'Only $count of $name in stock';
  }

  @override
  String removeItemLabel(String name) {
    return 'Remove $name from the bill';
  }

  @override
  String priceFieldLabel(String name) {
    return 'Price for $name';
  }

  @override
  String get voiceSpeechLanguageUnavailable =>
      'Android speech recognition is unavailable for this language. Check its speech language model in Android settings, then hold Speak again.';

  @override
  String get voiceHoldHint => 'Press and hold to speak';

  @override
  String get voiceAccessibleStart => 'Start recording without holding';

  @override
  String get voiceAccessibleFinish => 'Finish recording';

  @override
  String get voiceAccessibleCancel => 'Cancel recording';

  @override
  String get voiceReviewTitle => 'Review voice command';

  @override
  String get voiceListeningNow => 'Listening...';

  @override
  String get voiceProcessing => 'Understanding your request…';

  @override
  String get voiceHeardLabel => 'What I heard';

  @override
  String get voiceEditAction => 'Edit';

  @override
  String get voiceUpdateAction => 'Update';

  @override
  String get voiceEditFieldLabel => 'Correct the text';

  @override
  String voiceApplyChanges(int count) {
    return 'Apply $count change(s)';
  }

  @override
  String get voiceRetry => 'Retry';

  @override
  String get voiceSignInTitle => 'Sign in to use voice billing';

  @override
  String get voiceSignInBody =>
      'Sign in to your shop to use voice billing. You can still add items by tapping.';

  @override
  String voiceQuantitySubtotal(String quantityLabel, String subtotal) {
    return '$quantityLabel ($subtotal before tax and discounts)';
  }

  @override
  String get voiceCartUnchanged => 'Your cart has not changed.';

  @override
  String get voiceNeedsManual =>
      'Not applied by voice, please change it on the bill';

  @override
  String get voicePermissionTitle => 'Microphone access is off';

  @override
  String get voicePermissionBody =>
      'Allow microphone access in Settings to bill by voice. You can still add items by tapping.';

  @override
  String get voiceOpenSettings => 'Open Settings';

  @override
  String get voiceMicUnavailableTitle => 'Voice isn\'t available right now';

  @override
  String get voiceMicUnavailableBody =>
      'Speech recognition isn\'t available on this device at the moment. Try again, or add items by tapping.';

  @override
  String get voiceOfflineTitle => 'No internet connection';

  @override
  String get voiceOfflineBody =>
      'Your words are saved. Reconnect and tap Retry.';

  @override
  String get voiceNoSpeechTitle => 'I didn\'t catch that';

  @override
  String get voiceNoSpeechBody =>
      'Close review, then press and hold Speak. Speak close to the phone.';

  @override
  String get voiceNotUnderstoodTitle => 'I couldn\'t understand that';

  @override
  String get voiceNotUnderstoodBody =>
      'Edit the text and tap Update, or close review and press and hold Speak.';

  @override
  String get voiceServiceTitle => 'Voice assistant isn\'t available';

  @override
  String get voiceServiceBody =>
      'Please try again later, or add items by tapping.';

  @override
  String get voiceUncertainBanner => 'Please check these before applying';

  @override
  String voiceUnmatched(String name) {
    return 'Couldn\'t match \"$name\" to an item';
  }

  @override
  String get voiceLowStock => 'low stock';

  @override
  String voiceActSetQty(String item, int qty) {
    return '$item × $qty';
  }

  @override
  String voiceActAdd(int delta, String item) {
    return '+$delta more $item';
  }

  @override
  String voiceActSub(int delta, String item) {
    return '−$delta from $item';
  }

  @override
  String voiceActRemove(String item) {
    return 'Remove $item';
  }

  @override
  String get voiceActClear => 'Clear entire cart';

  @override
  String voiceActPrice(String item, String price) {
    return '$item → $price';
  }

  @override
  String voiceActDiscount(String value) {
    return 'Discount: $value';
  }

  @override
  String voiceActTax(String value) {
    return 'Tax: $value';
  }

  @override
  String voiceActPayment(String mode) {
    return 'Payment: $mode';
  }

  @override
  String voiceActCustomer(String name) {
    return 'Customer: $name';
  }

  @override
  String voiceActAddCustomer(String name) {
    return 'Add customer: $name';
  }

  @override
  String payAndSave(String amount) {
    return 'Pay & Save · $amount';
  }

  @override
  String get payAndPrint => 'Pay & Print';

  @override
  String get cashGivenLabel => 'Cash given by customer';

  @override
  String get cashExact => 'Exact cash';

  @override
  String cashChangeDue(String amount) {
    return 'Change to return: $amount';
  }

  @override
  String cashShortBy(String amount) {
    return 'Short by $amount';
  }

  @override
  String get cashExactMatch => 'Exact amount, no change';

  @override
  String get printPendingTitle => 'Print pending';

  @override
  String get printPendingBody =>
      'The bill is saved. Printing didn\'t finish. Tap Print to try again. Nothing will be billed twice.';

  @override
  String get printRetry => 'Print again';

  @override
  String get billSavedNotice => 'Bill saved';

  @override
  String get payAndPrintSettingTitle => 'Show Pay & Print at checkout';

  @override
  String get payAndPrintSettingSubtitle =>
      'Adds a one-step button that saves the bill and then prints it. If printing fails, the bill stays saved and you can print again.';

  @override
  String get methodGroupLabel => 'Payment method';

  @override
  String billSavedBanner(String number) {
    return 'Bill $number is saved';
  }

  @override
  String get invShare => 'Share';

  @override
  String get invPrint => 'Print';

  @override
  String get invShareSummary => 'Share Invoice Summary';

  @override
  String get billFinancialSummary => 'Financial summary';

  @override
  String get billHistory => 'Bill history';

  @override
  String get billOriginalAmount => 'Original invoice amount';

  @override
  String get billOriginalPayment => 'Original payment';

  @override
  String get billReturnedValue => 'Returned value';

  @override
  String get billRefunds => 'Refunds';

  @override
  String get billAdvanceUsed => 'Advance applied';

  @override
  String get billNetSales => 'Net sale';

  @override
  String get billRetainedPayment => 'Net payment retained';

  @override
  String get billOutstanding => 'Outstanding balance';

  @override
  String get billHistoryUnknown => 'Not recorded';

  @override
  String get billCreatedEvent => 'Bill created';

  @override
  String get billPaymentEvent => 'Payment received';

  @override
  String get billReturnedEvent => 'Items returned';

  @override
  String get billCancelledEvent => 'Bill cancelled';

  @override
  String get billRefundEvent => 'Refund credited to advance';

  @override
  String get billPartialReturn => 'Part Returned';

  @override
  String get billFullReturn => 'Returned';

  @override
  String get billReturnItems => 'Return items';

  @override
  String get billCancelAction => 'Cancel bill';

  @override
  String get billKeepAction => 'Keep bill';

  @override
  String get billCancelPrompt => 'Cancel this bill?';

  @override
  String get billCancelEffects =>
      'Remaining tracked stock will be restored and the sale reversed. This cannot be undone.';

  @override
  String get billRefundAdvanceNotice =>
      'The refund is credited to the customer?s advance balance.';

  @override
  String get billWalkInRefundNotice =>
      'Return any collected money to the customer separately.';

  @override
  String get billChangeFailed => 'Could not update the bill. Try again.';

  @override
  String get billHistoryFailed => 'Could not load bill history. Try again.';

  @override
  String get billPreviewRefund => 'Refund after this change';

  @override
  String get billPreviewTotal => 'Net sale after this change';

  @override
  String get billPreviewDue => 'Balance due after this change';

  @override
  String get billSyncPending => 'Not synced';

  @override
  String get billItemsHeading => 'Invoice items';

  @override
  String get aiReady => 'What would you like to know about your shop?';

  @override
  String get aiNoSales => 'There are no sales recorded today.';

  @override
  String aiTopSellerResult(String name, String units) {
    return 'Today’s top seller is $name. Units sold: $units.';
  }

  @override
  String aiSalesTodayResult(String amount, int count) {
    return 'Today: $amount across $count bills.';
  }

  @override
  String aiProfitResult(String amount) {
    return 'Today’s estimated profit is $amount.';
  }

  @override
  String aiWeekResult(String amount, int count, String average) {
    return 'This week: $amount across $count bills, averaging $average per day.';
  }

  @override
  String aiMonthResult(String amount, int count) {
    return 'This month: $amount across $count bills.';
  }

  @override
  String get aiStockSufficient => 'All items are sufficiently stocked.';

  @override
  String aiRestockResult(String items) {
    return 'Consider restocking these items:\n$items';
  }

  @override
  String aiCustomerResult(String customers) {
    return 'Your top customers:\n$customers';
  }

  @override
  String aiBillResult(int count) {
    return 'Bills created today: $count.';
  }

  @override
  String get aiNoItems => 'Add an item to see your stock here.';

  @override
  String aiInventoryResult(
      String available, String low, String empty, String total) {
    return 'In stock: $available\nLow stock: $low\nOut of stock: $empty\nTotal items: $total';
  }

  @override
  String get aiUnknownQuery =>
      'Try a suggested question about sales, stock or customers.';

  @override
  String get printerConnection => 'Printer Connection';

  @override
  String get printerConnectionStatus => 'Connection Status';

  @override
  String get printerPaperSettings => 'Paper Settings';

  @override
  String get printerPaperWidth => 'Paper Width';

  @override
  String get printerPrintSettings => 'Print Settings';

  @override
  String get printerDisconnectTitle => 'Disconnect Printer';

  @override
  String get printerDisconnectBody =>
      'Are you sure you want to disconnect the current printer?';

  @override
  String get printerDisconnect => 'Disconnect';

  @override
  String get printerTestPrint => 'Test Print';

  @override
  String get printerBluetoothPicker => 'Select Bluetooth Printer';

  @override
  String get printerUsbPicker => 'Select USB Printer';

  @override
  String get printerBluetooth => 'Bluetooth';

  @override
  String get printerUsb => 'USB';

  @override
  String get printerAutoPrint => 'Auto Print';

  @override
  String get printerAutoPrintHint => 'Print automatically after saving invoice';

  @override
  String get printerDuplicate => 'Print Duplicate';

  @override
  String get printerDuplicateHint => 'Print 2 copies of each invoice';

  @override
  String get printerShowTax => 'Show GST';

  @override
  String get printerShowTaxHint => 'Include GST amount on invoice';

  @override
  String get printerLogo => 'Print Logo';

  @override
  String get printerLogoHint => 'Print shop logo at top (PDF only)';

  @override
  String get printerQr => 'Print QR Code';

  @override
  String get printerQrHint => 'Print UPI QR code for payment';

  @override
  String get printerReconnect => 'Reconnect';

  @override
  String get printerAutoReconnect => 'Auto Reconnect';

  @override
  String get printerAutoReconnectHint =>
      'Reconnect to saved printer on app startup';

  @override
  String get notificationsMarkRead => 'Mark all read';

  @override
  String get notificationsEmptyHint =>
      'Stock alerts and shop updates will appear here.';

  @override
  String get syncIssuesTitle => 'Sync issues';

  @override
  String get syncRetryAll => 'Retry all';

  @override
  String get syncNoIssues => 'No sync issues - every bill is in the cloud.';

  @override
  String get syncRecordsNeedAttention =>
      'Items and customers needing attention';

  @override
  String get syncRenumber => 'Renumber & retry';

  @override
  String get upgradePlan => 'Upgrade plan';

  @override
  String get syncViewBill => 'View bill';

  @override
  String get syncPendingExplanation =>
      'These changes are saved on this phone. Review the entries below to finish syncing.';

  @override
  String get syncRecordConflict => 'Changed on another device';

  @override
  String get syncRecordCorrection => 'Review and correct';

  @override
  String get syncConflictReview =>
      'Review the current details before editing again.';

  @override
  String get syncRejectedReview =>
      'Open this record and check the details before trying again.';

  @override
  String get syncBillRetryHint => 'Review this bill or try syncing again.';

  @override
  String get cloudSync => 'Cloud Sync';

  @override
  String syncIssueCount(int count) {
    return '$count records need attention';
  }

  @override
  String lastSyncedAt(String date) {
    return 'Last synced: $date';
  }

  @override
  String get syncNever => 'This device has not synced yet.';

  @override
  String get syncInProgress => 'Syncing…';

  @override
  String get backupPickerFailed =>
      'Could not open the file picker. Please try again.';

  @override
  String get plansHeading => 'Plans';

  @override
  String get planCurrent => 'Current plan';

  @override
  String get planFree => 'Free';

  @override
  String get planConfirmPaid => 'Yes, I paid';

  @override
  String get planTryFree => 'Start 14-day free trial';

  @override
  String get planPaymentHint =>
      'UPI payments are checked manually. Your current plan keeps working during verification.';

  @override
  String get membersEmpty => 'No team members yet';

  @override
  String get memberOwner => 'Owner';

  @override
  String get memberManager => 'Manager';

  @override
  String get memberCashier => 'Cashier';

  @override
  String get syncMonthlyLimit => 'Monthly bill limit reached';

  @override
  String get syncDuplicateBill => 'Bill number already in use';

  @override
  String get loginSyncPending =>
      'Signed in. Shop data will sync when a connection is available.';

  @override
  String get loginConnecting => 'Connecting. This can take a moment.';

  @override
  String loginOtpDigit(int digit) {
    return 'Verification code digit $digit of 6';
  }

  @override
  String get helpFirstBill =>
      'From Home, choose New Bill or Speak. Add items, review the total, then choose a payment method.';

  @override
  String get helpOfflineSync =>
      'Bills can be saved offline. Open Sync Issues in Profile after reconnecting to see any entries that need attention.';

  @override
  String get helpBackup =>
      'Use Backup and Restore in Profile to save a copy of your shop data or restore a backup file.';

  @override
  String get planTrialStarted => 'Your 14-day Pro trial has started';

  @override
  String get planPaymentQuestion => 'Did the payment go through?';

  @override
  String get planPaymentSubmitted => 'Payment submitted';

  @override
  String get planInvoiceUsage => 'Invoices used this month';

  @override
  String get planStaffUsage => 'Staff members used';

  @override
  String get planTrialOffer => 'Try Pro Free for 14 Days';

  @override
  String get planProTrial => 'Pro Trial';

  @override
  String get planTrialEnded => 'Your Pro trial has ended.';

  @override
  String get okay => 'OK';

  @override
  String planSwitchAction(String plan) {
    return 'Switch to $plan';
  }

  @override
  String planSwitchSuccess(String plan) {
    return 'Switched to $plan';
  }

  @override
  String planPayViaUpi(String amount) {
    return 'Pay $amount via UPI';
  }

  @override
  String planPriceMonthly(String amount) {
    return '$amount per month';
  }

  @override
  String planTrialDays(int count) {
    return 'Days remaining: $count';
  }

  @override
  String planInvoiceLimit(String limit) {
    return 'Bills per month: $limit';
  }

  @override
  String planStaffLimit(String limit) {
    return 'Additional staff: $limit';
  }

  @override
  String get planUnlimited => 'Unlimited';

  @override
  String get planLoadFailed => 'Could not load plans';

  @override
  String planPaymentConfirmBody(String amount, String plan) {
    return 'Confirm the $amount payment for $plan in your UPI app.';
  }

  @override
  String planPaymentPending(String amount, String plan) {
    return 'Verification pending for the $amount payment for $plan.';
  }

  @override
  String get planTrialOnce => 'Each shop can use the Pro trial once.';

  @override
  String get planTrialBenefits =>
      'Use unlimited invoices, reports, AI Manager and other Pro features for 14 days.';

  @override
  String get planBasicNotice =>
      'The Basic plan has a monthly bill limit. Pro includes unlimited bills and additional features.';

  @override
  String get planClaimRecorded =>
      'Your payment claim is recorded. You can keep using the app during verification.';

  @override
  String get planStaffUpgrade => 'Staff management is available with Pro.';

  @override
  String get planInvoiceLimitReached =>
      'Bill limit reached. Pro includes unlimited bills.';

  @override
  String get planStaffLimitReached =>
      'Staff limit reached. Upgrade to invite more staff.';

  @override
  String planRenewalDate(String date) {
    return 'Renews or ends: $date';
  }

  @override
  String get printerNoUsb =>
      'No USB printers found. Connect your printer via OTG cable.';

  @override
  String get printerSendingTest => 'Sending test print...';

  @override
  String get printerDisconnectedNotice => 'Printer disconnected.';

  @override
  String get printerConnected => 'Connected';

  @override
  String get printerConnecting => 'Connecting...';

  @override
  String get printerNotConnected => 'Not Connected';

  @override
  String get printerConnectHint => 'No printer connected. Tap Connect above.';

  @override
  String get printerPairedDevices => 'Paired Bluetooth devices:';

  @override
  String get printerNoBluetooth =>
      'Pair a printer in system Bluetooth settings first.';

  @override
  String get printerConnectionFailed =>
      'Could not connect. Check the printer connection and try again.';

  @override
  String get printerTestSent => 'Test print sent.';

  @override
  String get printerTestFailed => 'Test print failed. Check the connection.';

  @override
  String get phoneAlreadyRegistered =>
      'This phone number is already registered. Try a different number.';

  @override
  String get syncFinished => 'Sync finished.';

  @override
  String get syncSomeNeedReview =>
      'Some records still need attention in Sync Issues.';

  @override
  String get syncSignInAgain => 'Sign in again to resume syncing.';

  @override
  String get syncWaitingConnection =>
      'Changes are saved here and will sync when a connection is available.';

  @override
  String get backupConfirmRestore => 'Restore this backup?';

  @override
  String get backupRestored => 'Backup restored';

  @override
  String get backupExitApp => 'Exit App Now';

  @override
  String get backupConfirmBody =>
      'Restoring replaces the current items, customers, bills and payments with the selected backup. Changes recorded since the backup will be lost.';

  @override
  String get backupRestartHint =>
      'Close and reopen Vaani to load the restored data.';

  @override
  String get backupSaveHint =>
      'Save a copy of items, customers, bills and payments outside this app.';

  @override
  String backupLastSaved(String date) {
    return 'Last backup: $date';
  }

  @override
  String get backupRestoring => 'Restoring…';

  @override
  String get membersLimitTitle => 'Staff limit reached';

  @override
  String get membersNotNow => 'Not now';

  @override
  String get membersLimitBody => 'Upgrade your plan to invite more staff.';

  @override
  String get inventoryBulkImport => 'Bulk Import Items';

  @override
  String get inventoryBulkImportHint =>
      'Add many items at once from a spreadsheet.';

  @override
  String get inventoryDownloadTemplate => 'Download Template';

  @override
  String get inventoryTemplateHint => 'An Excel sheet with the right columns';

  @override
  String get inventoryUploadSheet => 'Upload Filled Sheet';

  @override
  String get inventoryUploadHint => 'Review before anything is added';

  @override
  String get inventoryReviewImport => 'Review Import';

  @override
  String inventoryImportCount(int count) {
    return 'Import $count items';
  }
}
