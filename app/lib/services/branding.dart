import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repositories/settings_repository.dart';
import '../state/providers.dart';
import 'product_images.dart';

/// Do'kon logosi: ilova ichidagi standart rasm yoki Sozlamalarda tanlangan
/// boshqa rasm (`store.logo` — product_images papkasidagi fayl nomi).
class Branding {
  Branding._();

  static const logoAsset = 'assets/images/logo.png';
  static const emblemAsset = 'assets/images/emblem.png';

  /// Ekranda ko'rsatish uchun manba. Tanlangan rasm topilmasa — standart logo.
  static ImageProvider provider(String? custom) {
    if (custom != null && custom.isNotEmpty) {
      final p = ProductImages.provider(custom);
      if (p != null) return p;
    }
    return const AssetImage(logoAsset);
  }

  /// Chek (PDF / termoprinter) uchun logo baytlari.
  static Future<Uint8List> bytes(String? custom) async {
    if (!kIsWeb && custom != null && custom.isNotEmpty) {
      final f = ProductImages.resolve(custom);
      if (f != null) {
        try {
          return await f.readAsBytes();
        } catch (_) {}
      }
    }
    final data = await rootBundle.load(logoAsset);
    return data.buffer.asUint8List();
  }
}

/// Do'kon logosi vidjeti (sozlama o'zgarsa darhol yangilanadi).
class BrandLogo extends ConsumerWidget {
  const BrandLogo({super.key, this.height = 40, this.radius = 6});
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final custom = ref.watch(settingsProvider).value?[SettingKeys.storeLogo];
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image(
        image: Branding.provider(custom),
        height: height,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => Image.asset(Branding.logoAsset, height: height, fit: BoxFit.contain),
      ),
    );
  }
}
