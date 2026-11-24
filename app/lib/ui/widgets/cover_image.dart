import 'package:material_ui/material_ui.dart';

import '../theme/bhc_tokens.dart';

/// Podcast cover; a placeholder icon when there is no URL or the image cannot
/// be loaded. Rounded square by default ([radius], 8 by default so existing
/// callers are unchanged; the artboard uses [BhcRadius.row] for list rows and
/// [BhcRadius.tile] for tiles); a [circle] for the player.
class CoverImage extends StatelessWidget {
  const CoverImage({
    super.key,
    required this.url,
    required this.size,
    this.circle = false,
    this.radius = 8,
  });

  final Uri? url;
  final double size;

  /// Clips to a circle (ignores [radius]).
  final bool circle;

  /// Corner radius when not a [circle].
  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final placeholder = Container(
      width: size,
      height: size,
      color: colors.surfaceContainerHighest,
      child: Icon(
        Icons.podcasts,
        size: size / 2,
        color: colors.onSurfaceVariant,
      ),
    );
    final imageUrl = url;
    final image = imageUrl == null
        ? placeholder
        : Image.network(
            imageUrl.toString(),
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => placeholder,
          );
    return circle
        ? ClipOval(child: image)
        : ClipRRect(borderRadius: BorderRadius.circular(radius), child: image);
  }
}
