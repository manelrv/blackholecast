import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/share_link.dart';

/// Share links opened with the app from outside; the platform channel in the
/// app (`bootstrap.dart`), none in tests.
final incomingShareSourceProvider = Provider<IncomingShareSource>(
  (ref) => const NoIncomingShareSource(),
);
