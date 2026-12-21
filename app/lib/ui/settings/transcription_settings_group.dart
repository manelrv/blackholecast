import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/providers.dart';
import 'generated_transcripts_section.dart';
import 'settings_section.dart';
import 'transcription_settings_section.dart';

/// Settings > Transcription: the transcription settings and the generated
/// transcripts kept on this device.
class TranscriptionSettingsGroup extends ConsumerWidget {
  const TranscriptionSettingsGroup({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TranscriptionSettingsSection(
        // The models are chosen in Downloads and storage.
        onChangeModel: () => openSettingsSection(
          context,
          SettingsSection.downloads,
          target: SettingsTarget.models,
        ),
      ),
      // Kept transcripts are listed wherever there are some, even where this
      // platform cannot generate more.
      if (ref.watch(platformServicesProvider).onDeviceTranscription ||
          (ref.watch(generatedTranscriptsUsageProvider).value?.count ?? 0) > 0)
        const GeneratedTranscriptsRow(),
    ],
  );
}
