import 'package:flutter_test/flutter_test.dart';

import 'helpers/invite_home.dart';
import 'helpers/premium_card_home.dart';

/// The home screen's Premium card on small phones in English, German,
/// Russian and Ukrainian, with the shipped Latin font. See
/// helpers/premium_card_home.dart.
void main() {
  setUpAll(() => loadShippedFonts(rtl: false));
  premiumCardLayoutTests(['en', 'de', 'ru', 'uk']);
}
