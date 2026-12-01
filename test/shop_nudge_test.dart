import 'package:flutter_test/flutter_test.dart';
import 'package:the_messenger/domain/entities/analytics.dart';
import 'package:the_messenger/domain/entities/entities.dart';
import 'package:the_messenger/presentation/screens/shop/shop_screen.dart';

void main() {
  group('aureosPackFor', () {
    test('el pack más barato que cubre lo que falta', () {
      expect(aureosPackFor(1).id, 'aureos_small');
      expect(aureosPackFor(50).id, 'aureos_small');
      expect(aureosPackFor(51).id, 'aureos_medium');
      expect(aureosPackFor(200).id, 'aureos_large');
    });

    test('si ninguno alcanza, el más grande', () {
      expect(aureosPackFor(5000).id, 'aureos_mega');
    });

    test('cada slot de mensajero sin un Aureo lo cubre un solo pack', () {
      for (final cost in messengerSlotCosts.values) {
        expect(aureosPackFor(cost).aureosReward, greaterThanOrEqualTo(cost));
      }
    });
  });

  test('shop_nudge cumple los límites de Firebase', () {
    final e = AnalyticsEvent.shopNudge(
        source: 'hire', missing: 20, packId: 'aureos_small');
    expect(e.isValid, isTrue);
  });
}
