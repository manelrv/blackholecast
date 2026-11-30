import 'package:blackholecast/domain/transcription_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the catalogue has the two sizes of S2, in order', () {
    expect(transcriptionModels.map((m) => m.id), [
      TranscriptionModelId.standard,
      TranscriptionModelId.best,
    ]);
    expect(
      transcriptionModel(TranscriptionModelId.standard).fileName,
      'ggml-small-q5_1.bin',
    );
    expect(
      transcriptionModel(TranscriptionModelId.best).fileName,
      'ggml-large-v3-turbo-q5_0.bin',
    );
  });

  test('exact sizes and checksums of the upstream files', () {
    final standard = transcriptionModel(TranscriptionModelId.standard);
    final best = transcriptionModel(TranscriptionModelId.best);
    expect(standard.bytes, 190085487);
    expect(
      standard.sha256,
      'ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb',
    );
    expect(best.bytes, 574041195);
    expect(
      best.sha256,
      '394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2',
    );
    // 181 MiB and 547 MiB, as the design and S2 say.
    expect((standard.bytes / (1 << 20)).round(), 181);
    expect((best.bytes / (1 << 20)).round(), 547);
  });

  test('each model comes from the whisper.cpp Hugging Face repository', () {
    for (final m in transcriptionModels) {
      expect(
        m.url,
        Uri.parse(
          'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/'
          '${m.fileName}',
        ),
      );
      expect(m.url.scheme, 'https');
      expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(m.sha256), isTrue);
      expect(m.fileName, isNot(contains('/')));
      expect(m.licence, contains('MIT'));
    }
  });

  test('speed and notes of S2', () {
    final standard = transcriptionModel(TranscriptionModelId.standard);
    final best = transcriptionModel(TranscriptionModelId.best);
    expect(standard.minutesPerHour, 6);
    expect(standard.warmsDevice, isFalse);
    expect(standard.recommendedForCatalan, isFalse);
    expect(best.minutesPerHour, 15);
    expect(best.warmsDevice, isTrue);
    expect(best.recommendedForCatalan, isTrue);
  });

  test('ids and file names are unique', () {
    expect(transcriptionModels.map((m) => m.id).toSet().length, 2);
    expect(transcriptionModels.map((m) => m.fileName).toSet().length, 2);
  });

  test('ModelStatus progress is the received share', () {
    expect(const ModelStatus.absent().progress, 0);
    expect(
      const ModelStatus.downloading(received: 50, total: 200).progress,
      0.25,
    );
    expect(const ModelStatus.ready().progress, 1);
  });
}
