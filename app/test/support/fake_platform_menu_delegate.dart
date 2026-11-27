import 'package:flutter/widgets.dart';

/// The native menu double: keeps the menus the app sets, sends nothing to a
/// platform. Install it with [WidgetsBinding.platformMenuDelegate].
class FakePlatformMenuDelegate implements PlatformMenuDelegate {
  /// The last menus set; empty until a [PlatformMenuBar] sets some.
  List<PlatformMenuItem> menus = const [];
  var setCalls = 0;
  BuildContext? _locked;

  /// Every item in every menu and group, depth first.
  Iterable<PlatformMenuItem> get items sync* {
    Iterable<PlatformMenuItem> walk(Iterable<PlatformMenuItem> list) sync* {
      for (final item in list) {
        yield item;
        if (item is PlatformMenu) yield* walk(item.menus);
        if (item is PlatformMenuItemGroup) yield* walk(item.members);
      }
    }

    yield* walk(menus);
  }

  /// The labelled item (a menu or a leaf) named [label].
  PlatformMenuItem item(String label) =>
      items.singleWhere((i) => i.label == label);

  /// The top-level menu titles, in order.
  List<String> get titles => [for (final m in menus) m.label];

  @override
  void clearMenus() => menus = const [];

  @override
  void setMenus(List<PlatformMenuItem> topLevelMenus) {
    menus = topLevelMenus;
    setCalls++;
  }

  @override
  bool debugLockDelegate(BuildContext context) {
    if (_locked != null && _locked != context) return false;
    _locked = context;
    return true;
  }

  @override
  bool debugUnlockDelegate(BuildContext context) {
    if (_locked != context) return false;
    _locked = null;
    return true;
  }
}
