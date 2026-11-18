import 'package:flutter_test/flutter_test.dart';

import '../support/fake_queue_repository.dart';
import '../support/queue_repository_contract.dart';

void main() {
  group('FakeQueueRepository follows the QueueRepository contract', () {
    queueRepositoryContract((_) async => FakeQueueRepository());
  });
}
