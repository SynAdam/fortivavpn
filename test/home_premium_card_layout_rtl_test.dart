import 'package:flutter_test/flutter_test.dart';

import 'helpers/invite_home.dart';
import 'helpers/premium_card_home.dart';

/// The home screen's Premium card on small phones in Persian and Arabic,
/// right to left, with the shipped font. See helpers/premium_card_home.dart.
void main() {
  setUpAll(() => loadShippedFonts(rtl: true));
  premiumCardLayoutTests(['fa', 'ar']);
}
