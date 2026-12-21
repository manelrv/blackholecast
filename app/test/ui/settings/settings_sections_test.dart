import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, TargetPlatform;

import 'dart:ui' show Tristate;

import 'package:blackholecast/ui/widgets/group_label.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/settings/settings_screen.dart';
import 'package:blackholecast/ui/settings/settings_section.dart'
    show SettingsSectionBody;
import 'package:blackholecast/ui/shell/app_shell.dart';
import 'package:blackholecast/ui/widgets/readable_width.dart';
import 'package:blackholecast/ui/widgets/screen_header.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

/// The painted radio circle: radius 8 plus half its 2 px stroke.
const radioInkRadius = 9.0;

Finder sectionTile(SettingsSection s) =>
    find.byKey(ValueKey('settings-section-${s.name}'));

Finder sectionTitle() => find.byKey(const ValueKey('settings-section-title'));

String sectionTitleText(WidgetTester tester) =>
    tester.widget<Text>(sectionTitle()).data!;

/// One setting each section has, to tell it is the section on screen.
final sectionProbes = <SettingsSection, ({String title, Finder probe})>{
  SettingsSection.general: (
    title: l10n.settingsSectionGeneral,
    probe: find.text(l10n.settingsDefaultEpisodeSort),
  ),
  SettingsSection.playback: (
    title: l10n.settingsSectionPlayback,
    probe: find.text(l10n.settingsDefaultSpeed),
  ),
  SettingsSection.downloads: (
    title: l10n.settingsSectionDownloads,
    probe: find.text(l10n.settingsAllowMobileData),
  ),
  SettingsSection.transcription: (
    title: l10n.settingsSectionTranscription,
    probe: find.byKey(const ValueKey('settings-transcripts-link')),
  ),
  SettingsSection.notifications: (
    title: l10n.settingsSectionNotifications,
    probe: find.text(l10n.settingsNotifyNewEpisodes),
  ),
  SettingsSection.data: (
    title: l10n.settingsSectionData,
    probe: find.text(l10n.settingsExportAllData),
  ),
  SettingsSection.accountAbout: (
    title: l10n.settingsSectionAccountAbout,
    probe: find.text(l10n.settingsAccount),
  ),
};

Future<void> pumpSized(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await pumpApp(tester, FakePodcastRepository());
}

SemanticsData semanticsOf(WidgetTester tester, SettingsSection s) =>
    tester.getSemantics(sectionTile(s)).getSemanticsData();

void main() {
  group('phone: a list of sections that push their screens (S3)', () {
    testWidgets('lists the seven sections with a summary, in order', (
      tester,
    ) async {
      await pumpApp(tester, FakePodcastRepository());
      await openYouEntry(tester, l10n.settingsTitle);
      expect(find.byKey(const ValueKey('settings-title')), findsOneWidget);
      final ys = <double>[];
      for (final s in SettingsSection.values) {
        expect(sectionTile(s), findsOneWidget, reason: s.name);
        expect(
          find.descendant(
            of: sectionTile(s),
            matching: find.text(s.title(l10n)),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: sectionTile(s),
            matching: find.text(s.summary(l10n)),
          ),
          findsOneWidget,
        );
        ys.add(tester.getTopLeft(sectionTile(s)).dy);
      }
      expect(ys, [...ys]..sort());
      // The list holds no setting itself.
      expect(find.text(l10n.settingsDefaultSpeed), findsNothing);
    });

    testWidgets('a section is a button labelled with its title', (
      tester,
    ) async {
      await pumpApp(tester, FakePodcastRepository());
      await openYouEntry(tester, l10n.settingsTitle);
      final handle = tester.ensureSemantics();
      final data = semanticsOf(tester, SettingsSection.playback);
      expect(data.label, l10n.settingsSectionPlayback);
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.flagsCollection.isSelected, Tristate.isFalse);
      handle.dispose();
    });

    testWidgets('tapping a section pushes its screen, Back returns to the '
        'list', (tester) async {
      await pumpApp(tester, FakePodcastRepository());
      await openYouEntry(tester, l10n.settingsTitle);
      await tester.tap(sectionTile(SettingsSection.playback));
      await tester.pumpAndSettle();
      expect(sectionTitleText(tester), l10n.settingsSectionPlayback);
      expect(find.text(l10n.settingsDefaultSpeed), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(sectionTile(SettingsSection.playback), findsOneWidget);
      expect(sectionTitle(), findsNothing);
      expect(find.text(l10n.settingsDefaultSpeed), findsNothing);
    });
  });

  group('wide: sidebar and pane (S4)', () {
    for (final width in [700.0, 1000.0, 1400.0]) {
      testWidgets('$width wide: the first section is selected and shown', (
        tester,
      ) async {
        await pumpSized(tester, Size(width, 900));
        await openYouEntry(tester, l10n.settingsTitle);
        for (final s in SettingsSection.values) {
          expect(sectionTile(s), findsOneWidget, reason: s.name);
        }
        expect(
          tester.getTopLeft(sectionTile(SettingsSection.general)).dx,
          lessThan(tester.getTopLeft(find.text(l10n.settingsAppearance)).dx),
        );
        expect(find.text(l10n.settingsAppearance), findsOneWidget);
        expect(find.text(l10n.settingsDefaultSpeed), findsNothing);
        // No pushed screen: the section list and the pane are one screen.
        expect(sectionTitle(), findsNothing);
      });
    }

    for (final c in [
      (SettingsSection.general, find.text(l10n.settingsAppearance)),
      (
        SettingsSection.data,
        find.byKey(const ValueKey('settings-opml-import')),
      ),
      (SettingsSection.playback, find.text(l10n.settingsDefaultSpeed)),
    ]) {
      testWidgets('${c.$1.name}: the pane content starts at the top, next to '
          'the sidebar, capped at the readable width', (tester) async {
        await pumpSized(tester, const Size(1900, 1050));
        await openYouEntry(tester, l10n.settingsTitle);
        await tester.tap(sectionTile(c.$1));
        await tester.pumpAndSettle();
        final header = tester.getRect(find.byType(ScreenHeader));
        final divider = tester.getRect(find.byType(VerticalDivider));
        final pane = tester.getRect(find.byType(SettingsSectionBody));
        final row = tester.getRect(c.$2);
        // Top: within the group label's own padding of the header.
        expect(row.top - header.bottom, lessThan(48));
        // Start: within the page padding of the sidebar divider.
        expect(row.left - divider.right, lessThan(32));
        // Still capped: a tile does not stretch over the whole pane.
        expect(pane.width, greaterThan(readableMaxWidth));
        final tiles = find.descendant(
          of: find.byType(SettingsSectionBody),
          matching: find.byType(ListTile),
        );
        if (tiles.evaluate().isNotEmpty) {
          expect(
            tester.getRect(tiles.first).width,
            lessThanOrEqualTo(readableMaxWidth),
          );
        }
      });
    }

    testWidgets('selecting a section replaces the pane without pushing, and '
        'the selected item is announced as selected', (tester) async {
      await pumpSized(tester, const Size(1000, 900));
      await openYouEntry(tester, l10n.settingsTitle);
      final handle = tester.ensureSemantics();
      expect(
        semanticsOf(tester, SettingsSection.general).flagsCollection.isSelected,
        Tristate.isTrue,
      );
      final playback = semanticsOf(tester, SettingsSection.playback);
      expect(playback.flagsCollection.isSelected, Tristate.isFalse);
      expect(playback.label, l10n.settingsSectionPlayback);
      expect(playback.flagsCollection.isButton, isTrue);

      await tester.tap(sectionTile(SettingsSection.playback));
      await tester.pumpAndSettle();
      expect(find.text(l10n.settingsDefaultSpeed), findsOneWidget);
      expect(find.text(l10n.settingsAppearance), findsNothing);
      expect(find.byKey(const ValueKey('settings-title')), findsOneWidget);
      expect(
        semanticsOf(
          tester,
          SettingsSection.playback,
        ).flagsCollection.isSelected,
        Tristate.isTrue,
      );
      expect(
        semanticsOf(tester, SettingsSection.general).flagsCollection.isSelected,
        Tristate.isFalse,
      );
      handle.dispose();
      // Back leaves Settings in one step: nothing was pushed by selecting.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('you-title')), findsOneWidget);
    });
  });

  group('deep entries land on the right section (S5)', () {
    final cases =
        <
          ({
            String name,
            Future<void> Function(BuildContext) open,
            Finder target,
          })
        >[
          (
            name: 'openSettingsAtDownloads',
            open: openSettingsAtDownloads,
            target: find.widgetWithText(
              SwitchListTile,
              l10n.settingsAllowMobileData,
            ),
          ),
          (
            name: 'openSettingsAtMyFilesDeletion',
            open: openSettingsAtMyFilesDeletion,
            target: find.byKey(const ValueKey('settings-auto-delete-unplayed')),
          ),
        ];

    for (final wide in [false, true]) {
      for (final c in cases) {
        testWidgets('${c.name} (${wide ? 'wide' : 'phone'})', (tester) async {
          // A short window: the target must be scrolled to, not just built.
          await pumpSized(tester, Size(wide ? 1000 : 599, 520));
          await openTab(tester, ShellTab.you);
          final context = tester.element(
            find.byKey(const ValueKey('you-title')),
          );
          c.open(context);
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 200));
          }
          if (wide) {
            expect(
              semanticsOf(
                tester,
                SettingsSection.downloads,
              ).flagsCollection.isSelected,
              Tristate.isTrue,
            );
          } else {
            expect(sectionTitleText(tester), l10n.settingsSectionDownloads);
          }
          expect(c.target, findsOneWidget);
          final rect = tester.getRect(c.target);
          expect(rect.top, greaterThanOrEqualTo(0));
          expect(rect.top, lessThan(tester.view.physicalSize.height));
          if (!wide) {
            await tester.pageBack();
            await tester.pumpAndSettle();
            expect(sectionTile(SettingsSection.downloads), findsOneWidget);
          }
        });
      }
    }

    testWidgets('the You tab row opens Settings', (tester) async {
      await pumpApp(tester, FakePodcastRepository());
      await openYouEntry(tester, l10n.settingsTitle);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byType(AppShell), findsOneWidget);
    });
  });

  group('wide pane: one leading edge for every row (alignment)', () {
    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    ]) {
      for (final section in SettingsSection.values) {
        testWidgets('${platform.name} ${section.name}: labels, rows, controls '
            'and icons share one left edge, switches one right edge', (
          tester,
        ) async {
          debugDefaultTargetPlatformOverride = platform;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          await pumpSized(tester, const Size(1900, 1050));
          await openYouEntry(tester, l10n.settingsTitle);
          if (sectionTile(section).evaluate().isEmpty) return;
          await tester.tap(sectionTile(section));
          await tester.pumpAndSettle();
          final pane = find.byType(SettingsSectionBody);
          final inset = tester.getRect(find.byType(VerticalDivider)).right + 24;
          final lefts = <String, double>{};
          void add(String what, Finder f) {
            if (f.evaluate().isEmpty) return;
            lefts[what] = tester.getRect(f.first).left;
          }

          for (final w in tester.widgetList<GroupLabel>(
            find.descendant(of: pane, matching: find.byType(GroupLabel)),
          )) {
            add(
              'label ${w.text}',
              find.descendant(
                of: find.byWidget(w),
                matching: find.byType(Text),
              ),
            );
          }
          for (final t in tester.widgetList<ListTile>(
            find.descendant(of: pane, matching: find.byType(ListTile)),
          )) {
            final lead = t.leading ?? t.title!;
            final label = t.title is Text ? (t.title! as Text).data : '?';
            add(
              'row $label',
              find.descendant(
                of: find.byWidget(t),
                matching: find.byWidget(lead),
              ),
            );
          }
          // An icon that starts a row of icon and text.
          var n = 0;
          for (final row
              in find
                  .descendant(
                    of: pane,
                    matching: find.byWidgetPredicate(
                      (w) => w is Row && w.children.first is Icon,
                    ),
                  )
                  .evaluate()) {
            if (find
                .ancestor(
                  of: find.byWidget(row.widget),
                  matching: find.byWidgetPredicate(
                    (w) =>
                        w is ListTile ||
                        w is SegmentedButton ||
                        w is ButtonStyleButton,
                  ),
                )
                .evaluate()
                .isNotEmpty) {
              continue;
            }
            add(
              'icon row ${n++}',
              find.descendant(
                of: find.byWidget(row.widget),
                matching: find.byWidget((row.widget as Row).children.first),
              ),
            );
          }
          for (final seg
              in find
                  .descendant(
                    of: pane,
                    matching: find.byWidgetPredicate(
                      (w) => w is SegmentedButton,
                    ),
                  )
                  .evaluate()) {
            add('segmented ${n++}', find.byWidget(seg.widget));
          }
          // Free text (notes, hints, headings) that is not part of a tile,
          // label or control starts at the same edge.
          for (final t
              in find
                  .descendant(of: pane, matching: find.byType(Text))
                  .evaluate()) {
            final f = find.byWidget(t.widget);
            bool inside(bool Function(Widget) test) => find
                .ancestor(of: f, matching: find.byWidgetPredicate(test))
                .evaluate()
                .isNotEmpty;
            if (inside(
              (w) =>
                  (w is Row && w.children.any((c) => c is Icon)) ||
                  w is ListTile ||
                  w is GroupLabel ||
                  w is SegmentedButton ||
                  w is ButtonStyleButton ||
                  w is Switch,
            )) {
              continue;
            }
            add('text ${(t.widget as Text).data}', f);
          }
          expect(
            [
              for (final e in lefts.entries)
                if ((e.value - inset).abs() > 1)
                  '${e.key}: ${e.value} != $inset',
            ],
            isEmpty,
            reason: section.name,
          );

          final rights = <double>{};
          for (final sw
              in find
                  .descendant(of: pane, matching: find.byType(Switch))
                  .evaluate()) {
            rights.add(tester.getRect(find.byWidget(sw.widget)).right);
          }
          expect(rights.length, lessThanOrEqualTo(1), reason: '$rights');

          // What is seen, not the widget boxes: the painted radio circles
          // start on the leading edge, the visible end of a text button
          // (label) is on the switches' trailing edge.
          final circles = [
            for (final radio
                in find
                    .descendant(of: pane, matching: find.byType(Radio<String>))
                    .evaluate())
              tester
                      .getCenter(
                        find
                            .descendant(
                              of: find.byWidget(radio.widget),
                              matching: find.byType(CustomPaint),
                            )
                            .first,
                      )
                      .dx -
                  radioInkRadius,
          ];
          for (final left in circles) {
            expect(left, closeTo(inset, 1), reason: 'radio circle');
          }
          if (rights.isNotEmpty) {
            for (final button
                in find
                    .descendant(
                      of: pane,
                      matching: find.byWidgetPredicate(
                        (w) =>
                            w is ButtonStyleButton &&
                            w.key.toString().contains('model-action'),
                      ),
                    )
                    .evaluate()) {
              final label = find.descendant(
                of: find.byWidget(button.widget),
                matching: find.byType(Text),
              );
              expect(
                tester.getRect(label).right,
                closeTo(rights.single, 1),
                reason: 'model action label vs switch',
              );
            }
          }
        });
      }
    }
  });

  group('every section shows its settings', () {
    for (final wide in [false, true]) {
      testWidgets('${wide ? 'wide' : 'phone'}: the seven sections', (
        tester,
      ) async {
        if (wide) {
          await pumpSized(tester, const Size(1000, 900));
        } else {
          await pumpApp(tester, FakePodcastRepository());
        }
        await openYouEntry(tester, l10n.settingsTitle);
        for (final s in SettingsSection.values) {
          final expected = sectionProbes[s]!;
          await tester.ensureVisible(sectionTile(s));
          await tester.pump();
          await tester.tap(sectionTile(s));
          await tester.pumpAndSettle();
          if (!wide) expect(sectionTitleText(tester), expected.title);
          await tester.ensureVisible(expected.probe);
          expect(expected.probe, findsOneWidget, reason: s.name);
          if (!wide) {
            await tester.pageBack();
            await tester.pumpAndSettle();
          }
        }
      });
    }
  });
}
