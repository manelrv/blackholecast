/// The Whisper models the app can download for on-device transcription (D34,
/// S2), their state on this device, and the interfaces the Settings screen and
/// the job runner use.
///
/// Pure Dart: the downloader is `data/transcription/http_model_manager.dart`.
library;

/// The two sizes of S2.
enum TranscriptionModelId { standard, best }

/// One downloadable model: a ggml file of whisper.cpp.
class TranscriptionModel {
  const TranscriptionModel({
    required this.id,
    required this.fileName,
    required this.urlString,
    required this.bytes,
    required this.sha256,
    required this.minutesPerHour,
    required this.warmsDevice,
    required this.recommendedForCatalan,
    this.licence = whisperModelLicence,
  });

  final TranscriptionModelId id;

  /// The file name upstream and on disk; never has a directory part.
  final String fileName;

  final String urlString;

  /// The exact size of the file in bytes, checked before it is marked ready.
  final int bytes;

  /// Lowercase hex SHA-256 of the file, checked before it is marked ready.
  final String sha256;

  /// Rough minutes of work per hour of audio on a recent iPhone (S2).
  final int minutesPerHour;

  /// Reaches the serious thermal state on a phone (S2, S9).
  final bool warmsDevice;

  /// S2: recommended for Catalan.
  final bool recommendedForCatalan;

  /// The licence of the weights.
  final String licence;

  Uri get url => Uri.parse(urlString);
}

/// The weights are OpenAI Whisper's, converted to ggml by whisper.cpp; the
/// Hugging Face repository `ggerganov/whisper.cpp` is tagged `license:mit` and
/// `github.com/openai/whisper` says "code and model weights are released under
/// the MIT License" (checked 2026-11-30).
const whisperModelLicence =
    'MIT (OpenAI Whisper weights, converted to ggml by whisper.cpp)';

const _repository = 'https://huggingface.co/ggerganov/whisper.cpp/resolve/main';

/// The catalogue, in the order the UI lists it. The sizes and checksums are
/// those of the upstream files (verified 2026-11-30 against the downloaded
/// files and the `x-linked-size` header of the host).
const transcriptionModels = <TranscriptionModel>[
  TranscriptionModel(
    id: TranscriptionModelId.standard,
    fileName: 'ggml-small-q5_1.bin',
    urlString: '$_repository/ggml-small-q5_1.bin',
    bytes: 190085487, // 181 MiB
    sha256: 'ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb',
    minutesPerHour: 6,
    warmsDevice: false,
    recommendedForCatalan: false,
  ),
  TranscriptionModel(
    id: TranscriptionModelId.best,
    fileName: 'ggml-large-v3-turbo-q5_0.bin',
    urlString: '$_repository/ggml-large-v3-turbo-q5_0.bin',
    bytes: 574041195, // 547 MiB
    sha256: '394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2',
    minutesPerHour: 15,
    warmsDevice: true,
    recommendedForCatalan: true,
  ),
];

TranscriptionModel transcriptionModel(TranscriptionModelId id) =>
    transcriptionModels.firstWhere((m) => m.id == id);

enum ModelPhase {
  /// Nothing on disk.
  absent,

  /// Transferring.
  downloading,

  /// All bytes received; checking size and checksum.
  verifying,

  /// A partial file is kept; [ModelManager.download] resumes it.
  paused,

  /// Verified and usable.
  ready,
}

/// Why the last attempt did not finish.
enum ModelFailure {
  /// No connection.
  noNetwork,

  /// On mobile data while "Download using mobile data" is off.
  wifiRequired,

  /// Not enough free space; see [ModelStatus.neededBytes].
  insufficientSpace,

  /// The transfer broke off (the partial file is kept).
  network,

  /// The server did not answer with the file.
  server,

  /// The file did not match the expected size or checksum; it was deleted.
  corrupt,

  /// The file could not be written.
  storage,
}

/// The state of one model.
class ModelStatus {
  const ModelStatus.absent({this.failure, this.neededBytes})
    : phase = ModelPhase.absent,
      receivedBytes = 0,
      totalBytes = 0;

  const ModelStatus.downloading({required int received, required int total})
    : phase = ModelPhase.downloading,
      receivedBytes = received,
      totalBytes = total,
      failure = null,
      neededBytes = null;

  const ModelStatus.verifying()
    : phase = ModelPhase.verifying,
      receivedBytes = 0,
      totalBytes = 0,
      failure = null,
      neededBytes = null;

  const ModelStatus.paused({
    required int received,
    required int total,
    this.failure,
    this.neededBytes,
  }) : phase = ModelPhase.paused,
       receivedBytes = received,
       totalBytes = total;

  const ModelStatus.ready()
    : phase = ModelPhase.ready,
      receivedBytes = 0,
      totalBytes = 0,
      failure = null,
      neededBytes = null;

  final ModelPhase phase;
  final int receivedBytes;
  final int totalBytes;

  /// The reason of the last failed attempt, on [ModelPhase.absent] and
  /// [ModelPhase.paused]; null for a plain pause or a model never tried.
  final ModelFailure? failure;

  /// With [ModelFailure.insufficientSpace]: the free space the download needs
  /// (what is still to download plus the margin).
  final int? neededBytes;

  /// 0 to 1.
  double get progress {
    if (phase == ModelPhase.ready || phase == ModelPhase.verifying) return 1;
    if (totalBytes <= 0) return 0;
    return (receivedBytes / totalBytes).clamp(0.0, 1.0);
  }

  @override
  bool operator ==(Object other) =>
      other is ModelStatus &&
      other.phase == phase &&
      other.receivedBytes == receivedBytes &&
      other.totalBytes == totalBytes &&
      other.failure == failure &&
      other.neededBytes == neededBytes;

  @override
  int get hashCode =>
      Object.hash(phase, receivedBytes, totalBytes, failure, neededBytes);

  @override
  String toString() =>
      'ModelStatus($phase, $receivedBytes/$totalBytes, $failure)';
}

/// Downloads, verifies, stores and deletes the models. Nothing here throws:
/// outcomes are in [ModelStatus].
abstract interface class ModelManager {
  /// The status of every model: the current map on listen, then every change.
  Stream<Map<TranscriptionModelId, ModelStatus>> watch();

  ModelStatus status(TranscriptionModelId id);

  /// Reads the disk: a verified file is ready, a partial one is paused.
  Future<void> start();

  /// Downloads (or resumes) [id]. Completes when the attempt ends: ready,
  /// paused (interrupted), failed or cancelled. Does nothing for a model that
  /// is ready or already downloading.
  Future<void> download(TranscriptionModelId id);

  /// Stops [id] and discards its partial file.
  Future<void> cancel(TranscriptionModelId id);

  /// Removes [id] from the device (cancelling a running download). Generated
  /// transcripts are not touched (S7).
  Future<void> delete(TranscriptionModelId id);

  /// The path of a ready model, else null.
  String? pathOf(TranscriptionModelId id);
}

/// The model the "Transcribe" action uses unless the episode asks for another
/// one (device only).
abstract interface class TranscriptionModelPreferences {
  /// The current default (standard until chosen), then every change.
  Stream<TranscriptionModelId> watchDefault();

  Future<void> setDefault(TranscriptionModelId id);
}
