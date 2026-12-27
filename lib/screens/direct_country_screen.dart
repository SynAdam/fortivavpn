import 'package:flutter/material.dart';

import '../core/design_system.dart';
import '../core/form_factor.dart';
import '../l10n/generated/app_localizations.dart';
import '../services/device_place.dart';
import '../services/direct_country.dart';
import '../utils/countries.dart';
import '../utils/country_order.dart';
import '../widgets/arrows_leave_field.dart';
import '../widgets/readable_width.dart';
import '../widgets/server_title.dart';
import '../widgets/ui/pressable.dart';

/// The picker for "a country's sites without the VPN": Off, then the
/// country picked now and this device's own country, then every country
/// in the app's language, with a search over them.
///
/// [open] answers what the person chose: the country's code in lower
/// case, '' for Off, or null when they went back without a choice.
class DirectCountryScreen extends StatefulWidget {
  const DirectCountryScreen({
    super.key,
    required this.selected,
    this.deviceCountry,
  });

  /// The country picked now, as DirectCountry.of gives it, or null for Off.
  final String? selected;

  /// The country to offer near the top, as this device's; null to read it
  /// from the device (the SIM card's country, then the phone's region).
  /// Tests pass their own.
  final Future<String?> Function()? deviceCountry;

  static Future<String?> open(BuildContext context, {String? selected}) {
    return Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ReadableWidth(child: DirectCountryScreen(selected: selected)),
      ),
    );
  }

  /// This device's country by the SIM card, then by the phone's region
  /// setting. Never the address the requests come from: with the tunnel up
  /// that is the server's country.
  static Future<String?> readDeviceCountry() async {
    final sim = await DevicePlace().simCountry();
    if (sim != null && CountryNames.isCountry(sim)) return sim.toUpperCase();
    final region =
        WidgetsBinding.instance.platformDispatcher.locale.countryCode;
    if (region != null && CountryNames.isCountry(region)) {
      return region.toUpperCase();
    }
    return null;
  }

  @override
  State<DirectCountryScreen> createState() => _DirectCountryScreenState();
}

class _DirectCountryScreenState extends State<DirectCountryScreen> {
  final _search = TextEditingController();
  String _query = '';
  String? _device;

  late final String? _selected = widget.selected?.toUpperCase();

  @override
  void initState() {
    super.initState();
    (widget.deviceCountry ?? DirectCountryScreen.readDeviceCountry)().then((
      code,
    ) {
      if (mounted && code != null) setState(() => _device = code);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _pick(String? code) =>
      Navigator.pop(context, code == null ? '' : code.toLowerCase());

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final language = appLanguage(context);
    String name(String code) => CountryNames.nameOf(code, language) ?? code;

    final all =
        [for (final code in DirectCountry.codes) (code: code, name: name(code))]
          ..sort(
            (a, b) => CountryOrder.key(
              a.name,
              language,
            ).compareTo(CountryOrder.key(b.name, language)),
          );
    final query = _query.trim();
    final searching = query.isNotEmpty;
    final shown = searching
        ? [
            for (final c in all)
              if (CountryOrder.matches(c.name, query) ||
                  CountryOrder.matches(
                    CountryNames.nameOf(c.code, CountryNames.fallbackLanguage)!,
                    query,
                  ) ||
                  c.code == query.toUpperCase())
                c,
          ]
        : all;

    final rows = <Widget>[
      if (!searching) ...[
        _CountryRow(
          title: l10n.directCountryOff,
          subtitle: l10n.directCountryOffDetail,
          selected: _selected == null,
          onTap: () => _pick(null),
        ),
        if (_selected != null)
          _CountryRow(
            title: name(_selected),
            subtitle: _selected == _device
                ? l10n.directCountryDeviceRegion
                : null,
            selected: true,
            onTap: () => _pick(_selected),
          ),
        if (_device != null && _device != _selected)
          _CountryRow(
            title: name(_device!),
            subtitle: l10n.directCountryDeviceRegion,
            selected: false,
            onTap: () => _pick(_device),
          ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: AppDesign.space8),
          child: Divider(height: 1, thickness: 1, color: AppDesign.hairline),
        ),
      ],
      if (shown.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Text(
            l10n.directCountryNoMatch,
            textAlign: TextAlign.center,
            style: AppDesign.textTheme.bodyLarge?.copyWith(
              color: AppDesign.textTertiary,
            ),
          ),
        ),
    ];

    return Scaffold(
      backgroundColor: AppDesign.canvas,
      appBar: FullWidthBar(
        AppBar(
          title: Text(l10n.directCountryPickTitle),
          backgroundColor: AppDesign.appBarColor,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
            child: ArrowsLeaveField(
              child: TextField(
                controller: _search,
                onChanged: (value) => setState(() => _query = value),
                style: AppDesign.textTheme.bodyLarge,
                decoration: InputDecoration(
                  hintText: l10n.directCountrySearch,
                  hintStyle: AppDesign.textTheme.bodyLarge?.copyWith(
                    color: AppDesign.textTertiary,
                  ),
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    color: AppDesign.textTertiary,
                    size: 20,
                  ),
                  suffixIcon: searching
                      ? IconButton(
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).clearButtonTooltip,
                          icon: const Icon(
                            Icons.close_rounded,
                            color: AppDesign.textTertiary,
                            size: 18,
                          ),
                          onPressed: () {
                            _search.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: AppDesign.surfaceLow,
                  border: OutlineInputBorder(
                    borderRadius: AppDesign.borderRadiusMedium,
                    borderSide: const BorderSide(
                      color: AppDesign.outlineVariant,
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: AppDesign.borderRadiusMedium,
                    borderSide: const BorderSide(
                      color: AppDesign.outlineVariant,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: AppDesign.borderRadiusMedium,
                    borderSide: const BorderSide(
                      color: AppDesign.steelLight,
                      width: 1.5,
                    ),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            // Lazy: the countries are about 250 rows.
            child: ListView.builder(
              padding: AppDesign.clearOfNavBar(
                context,
                const EdgeInsets.fromLTRB(16, 4, 16, 24),
              ),
              itemCount: rows.length + shown.length,
              itemBuilder: (context, i) {
                if (i < rows.length) return rows[i];
                final country = shown[i - rows.length];
                return _CountryRow(
                  key: ValueKey(country.code),
                  title: country.name,
                  selected: country.code == _selected,
                  onTap: () => _pick(country.code),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// One choice: a name, and a line under it for Off and for this device's
/// country. Only the chosen one is raised a tone, with an ember edge and a
/// check, as the language picker's rows are.
class _CountryRow extends StatelessWidget {
  const _CountryRow({
    super.key,
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppDesign.space4),
      child: Semantics(
        container: true,
        selected: selected,
        child: Pressable(
          onTap: onTap,
          // A TV remote starts on the choice already made, near the top,
          // so the centre button keeps it and the arrows move from it.
          autofocus: FormFactor.isTv && selected,
          color: selected ? AppDesign.surfaceHigh : Colors.transparent,
          border: selected
              ? const BorderSide(color: AppDesign.brandBright, width: 1.5)
              : BorderSide.none,
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: AppDesign.textTheme.bodyLarge?.copyWith(
                            color: AppDesign.textPrimary,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                        if (subtitle != null)
                          Padding(
                            padding: const EdgeInsets.only(
                              top: AppDesign.space2,
                            ),
                            child: Text(
                              subtitle!,
                              style: AppDesign.textTheme.bodySmall?.copyWith(
                                color: AppDesign.textTertiary,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (selected)
                  const Padding(
                    padding: EdgeInsetsDirectional.only(start: 12),
                    child: Icon(
                      Icons.check_circle_rounded,
                      color: AppDesign.brandBright,
                      size: 20,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
