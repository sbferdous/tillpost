class TenderCalculator {
  /// Computes the change to return to the customer.
  /// If cash tendered is less than total payable, returns 0.0.
  /// Rounds accurately to 2 decimal places.
  static double calculateChange({
    required double totalPayable,
    required double cashTendered,
  }) {
    if (cashTendered < totalPayable) return 0.0;
    final diff = cashTendered - totalPayable;
    return double.parse(diff.toStringAsFixed(2));
  }

  /// Determines whether the tendered cash satisfies the bill.
  /// Requires totalPayable > 0 to prevent checking out empty carts.
  static bool isSufficient({
    required double totalPayable,
    required double cashTendered,
  }) {
    return totalPayable > 0 && cashTendered >= totalPayable;
  }

  /// Computes the remaining shortfall if tendered amount is insufficient.
  /// If cash tendered is sufficient or exceeds payable, returns 0.0.
  static double calculateShortfall({
    required double totalPayable,
    required double cashTendered,
  }) {
    if (cashTendered >= totalPayable) return 0.0;
    final diff = totalPayable - cashTendered;
    return double.parse(diff.toStringAsFixed(2));
  }
}
