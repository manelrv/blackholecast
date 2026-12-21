import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/images/cover_cache_manager.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart' show BhcMotion;
import '../theme/bhc_shapes.dart';

/// Podcast cover; a placeholder icon when there is no URL or the image cannot
/// be loaded. A `file:` URL (the cover of a file of My files, a copy in the
/// app's storage) is read from disk, not fetched or cached. Rounded square by default ([radius]; without it, 0.8 of the
/// theme's [BhcShapes.row]; the artboard uses [BhcShapes.row] for list rows
/// and [BhcShapes.tile] for tiles); the hero shape ([circle]) for the player.
///
/// The image goes through the app's disk cache of 600 px thumbnails
/// ([coverCacheManagerProvider]) and is decoded at the size it is drawn
/// (size x device pixel ratio, at most the stored size), so scrolling back
/// does not download or decode it again. It fades in over 150 ms (instantly
/// when animations are off).
class CoverImage extends ConsumerWidget {
  const CoverImage({
    super.key,
    required this.url,
    required this.size,
    this.circle = false,
    this.radius,
  });

  final Uri? url;
  final double size;

  /// Clips to the theme's hero shape (ignores [radius]): a circle, or a
  /// square with [BhcShapes.heroRadius] when the theme says so.
  final bool circle;

  /// Corner radius when not a [circle]; null uses 0.8 of [BhcShapes.row].
  final double? radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final shapes = BhcShapes.of(context);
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
    final Widget image;
    if (imageUrl == null) {
      image = placeholder;
    } else if (imageUrl.scheme == 'file') {
      final media = MediaQuery.of(context);
      image = Image.file(
        File.fromUri(imageUrl),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: (size * media.devicePixelRatio).round().clamp(
          1,
          coverDiskSide,
        ),
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => placeholder,
      );
    } else {
      final media = MediaQuery.of(context);
      final decoded = (size * media.devicePixelRatio).round().clamp(
        1,
        coverDiskSide,
      );
      final fade = media.disableAnimations
          ? Duration.zero
          : BhcMotion.of(context).fade;
      image = CachedNetworkImage(
        imageUrl: imageUrl.toString(),
        cacheManager: ref.watch(coverCacheManagerProvider),
        width: size,
        height: size,
        fit: BoxFit.cover,
        maxWidthDiskCache: coverDiskSide,
        maxHeightDiskCache: coverDiskSide,
        // Width only: a non-square cover keeps its proportions and
        // BoxFit.cover crops it; both would squeeze it into a square.
        memCacheWidth: decoded,
        fadeInDuration: fade,
        fadeOutDuration: fade,
        placeholder: (_, _) => placeholder,
        errorWidget: (_, _, _) => placeholder,
      );
    }
    if (circle && shapes.hero == BhcHero.circle) return ClipOval(child: image);
    return shapes.clip(
      circle ? shapes.heroRadius : radius ?? shapes.row * 0.8,
      child: image,
    );
  }
}
