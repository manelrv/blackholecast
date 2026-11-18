import 'package:material_ui/material_ui.dart';

/// Square podcast cover; a placeholder icon when there is no URL or the
/// image cannot be loaded.
class CoverImage extends StatelessWidget {
  const CoverImage({super.key, required this.url, required this.size});

  final Uri? url;
  final double size;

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
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: imageUrl == null
          ? placeholder
          : Image.network(
              imageUrl.toString(),
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }
}
