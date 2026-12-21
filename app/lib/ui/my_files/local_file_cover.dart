import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';

/// The cover of a file of My files: its embedded cover (a file in the app's
/// storage), else the cover of the matched episode of a followed podcast (S15,
/// a remote URL shown through [CoverImage] and the app's cover cache), else a
/// generic music icon.
class LocalFileCover extends StatelessWidget {
  const LocalFileCover({
    super.key,
    required this.path,
    required this.size,
    this.url,
  });

  final String? path;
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
        Icons.music_note,
        size: size / 2,
        color: colors.onSurfaceVariant,
      ),
    );
    final cover = path;
    final remote = url;
    if (cover == null && remote != null) {
      return CoverImage(url: remote, size: size);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(BhcShapes.of(context).row),
      child: cover == null
          ? placeholder
          : Image.file(
              File(cover),
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                  .round(),
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }
}
