import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/feed/feed_fetcher.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';

/// Subscribes to a feed by URL, with optional credentials. Pops with the
/// subscribed `Podcast` on success.
class AddPodcastScreen extends ConsumerStatefulWidget {
  const AddPodcastScreen({super.key});

  @override
  ConsumerState<AddPodcastScreen> createState() => _AddPodcastScreenState();
}

class _AddPodcastScreenState extends ConsumerState<AddPodcastScreen> {
  final _url = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _private = false;
  bool _working = false;
  bool _invalidUrl = false;
  FeedFetchErrorKind? _error;

  @override
  void dispose() {
    _url.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  /// Adds `https://` when there is no scheme; null when it cannot be parsed.
  static Uri? _parse(String input) {
    final text = input.trim();
    if (text.isEmpty || text.contains(RegExp(r'\s'))) return null;
    final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
    if (uri == null || uri.host.isEmpty) return null;
    return uri;
  }

  Future<void> _subscribe() async {
    final url = _parse(_url.text);
    if (url == null) {
      setState(() {
        _invalidUrl = true;
        _error = null;
      });
      return;
    }
    setState(() {
      _invalidUrl = false;
      _error = null;
      _working = true;
    });
    final repository = ref.read(podcastRepositoryProvider);
    try {
      final podcast = await repository.subscribe(
        url,
        credentials: _private
            ? FeedCredentials(
                username: _username.text,
                password: _password.text,
              )
            : null,
      );
      if (mounted) Navigator.of(context).pop(podcast);
    } on FeedFetchException catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          _error = e.kind;
        });
      }
    }
  }

  static String _message(AppLocalizations l10n, FeedFetchErrorKind kind) =>
      switch (kind) {
        FeedFetchErrorKind.invalidUrl => l10n.feedErrorInvalidUrl,
        FeedFetchErrorKind.network => l10n.feedErrorNetwork,
        FeedFetchErrorKind.timeout => l10n.feedErrorTimeout,
        FeedFetchErrorKind.unauthorized => l10n.feedErrorUnauthorized,
        FeedFetchErrorKind.notFound => l10n.feedErrorNotFound,
        FeedFetchErrorKind.httpStatus => l10n.feedErrorHttpStatus,
        FeedFetchErrorKind.tooManyRedirects => l10n.feedErrorTooManyRedirects,
        FeedFetchErrorKind.tooLarge => l10n.feedErrorTooLarge,
        FeedFetchErrorKind.notAFeed => l10n.feedErrorNotAFeed,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final error = _error;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.addPodcast)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _url,
            autofocus: true,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enabled: !_working,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _working ? null : _subscribe(),
            decoration: InputDecoration(
              labelText: l10n.feedUrlLabel,
              errorText: _invalidUrl ? l10n.feedUrlInvalid : null,
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.privateFeedLabel),
            value: _private,
            onChanged: _working ? null : (v) => setState(() => _private = v),
          ),
          if (_private) ...[
            TextField(
              controller: _username,
              enabled: !_working,
              autocorrect: false,
              decoration: InputDecoration(labelText: l10n.usernameLabel),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              enabled: !_working,
              obscureText: true,
              autocorrect: false,
              decoration: InputDecoration(labelText: l10n.passwordLabel),
            ),
          ],
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _message(l10n, error),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _working ? null : _subscribe,
            child: _working
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(l10n.subscribeButton),
          ),
        ],
      ),
    );
  }
}
