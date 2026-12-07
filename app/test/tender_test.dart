import 'package:flutter_test/flutter_test.dart';
import 'package:app/utils/tender_calculator.dart';

void main() {
  group('TenderCalculator Mathematics & Logic Tests', () {
    test('1. Exact payment: change is 0.0, isSufficient is true, shortfall is 0.0', () {
      final change = TenderCalculator.calculateChange(
        totalPayable: 4500.0,
        cashTendered: 4500.0,
      );
      final sufficient = TenderCalculator.isSufficient(
        totalPayable: 4500.0,
        cashTendered: 4500.0,
      );
      final shortfall = TenderCalculator.calculateShortfall(
        totalPayable: 4500.0,
        cashTendered: 4500.0,
      );

      expect(change, 0.0);
      expect(sufficient, isTrue);
      expect(shortfall, 0.0);
    });

    test('2. Overpayment (BDT 5,000 note on BDT 4,500 total): change is 500.0', () {
      final change = TenderCalculator.calculateChange(
        totalPayable: 4500.0,
        cashTendered: 5000.0,
      );
      final sufficient = TenderCalculator.isSufficient(
        totalPayable: 4500.0,
        cashTendered: 5000.0,
      );
      final shortfall = TenderCalculator.calculateShortfall(
        totalPayable: 4500.0,
        cashTendered: 5000.0,
      );

      expect(change, 500.0);
      expect(sufficient, isTrue);
      expect(shortfall, 0.0);
    });

    test('3. Underpayment (BDT 4,000 on BDT 4,500 total): shortfall is 500.0, sufficient is false', () {
      final change = TenderCalculator.calculateChange(
        totalPayable: 4500.0,
        cashTendered: 4000.0,
      );
      final sufficient = TenderCalculator.isSufficient(
        totalPayable: 4500.0,
        cashTendered: 4000.0,
      );
      final shortfall = TenderCalculator.calculateShortfall(
        totalPayable: 4500.0,
        cashTendered: 4000.0,
      );

      expect(change, 0.0);
      expect(sufficient, isFalse);
      expect(shortfall, 500.0);
    });

    test('4. Floating point precision is rounded to 2 decimal places', () {
      final change = TenderCalculator.calculateChange(
        totalPayable: 199.95,
        cashTendered: 200.00,
      );
      expect(change, 0.05);

      final shortfall = TenderCalculator.calculateShortfall(
        totalPayable: 200.75,
        cashTendered: 150.50,
      );
      expect(shortfall, 50.25);
    });

    test('5. Zero total payable is never sufficient (prevents empty cart sale)', () {
      expect(
        TenderCalculator.isSufficient(totalPayable: 0.0, cashTendered: 500.0),
        isFalse,
      );
      expect(
        TenderCalculator.isSufficient(totalPayable: 0.0, cashTendered: 0.0),
        isFalse,
      );
    });

    test('6. Zero cash tendered on positive total payable reports full shortfall', () {
      expect(
        TenderCalculator.calculateShortfall(totalPayable: 4500.0, cashTendered: 0.0),
        4500.0,
      );
      expect(
        TenderCalculator.isSufficient(totalPayable: 4500.0, cashTendered: 0.0),
        isFalse,
      );
      expect(
        TenderCalculator.calculateChange(totalPayable: 4500.0, cashTendered: 0.0),
        0.0,
      );
    });

    test('7. High-value retail transaction (100,000 tendered on 85,500)', () {
      final change = TenderCalculator.calculateChange(
        totalPayable: 85500.0,
        cashTendered: 100000.0,
      );
      expect(change, 14500.0);
      expect(
        TenderCalculator.isSufficient(totalPayable: 85500.0, cashTendered: 100000.0),
        isTrue,
      );
    });
  });
}
