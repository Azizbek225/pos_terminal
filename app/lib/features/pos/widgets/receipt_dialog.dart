import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants.dart';
import '../../../core/formatters.dart';
import '../../../data/repositories/sale_repository.dart';
import '../../../services/printing/printer_config.dart';
import '../../../services/printing/receipt_layout.dart';
import '../../../services/printing/receipt_share.dart';
import '../../../state/providers.dart';
import '../../shell/common_widgets.dart';
import 'admin_approval_dialog.dart';

/// Chekni ekranda ko'rsatish (printerga chiqadigan maket bilan bir xil),
/// qayta chop etish va (Admin uchun) qaytarish.
Future<void> showReceiptDialog(BuildContext context, WidgetRef ref, String saleId, {bool allowRefund = false}) async {
  final s = await ref.read(saleRepoProvider).getWithItems(saleId);
  if (s == null || !context.mounted) return;
  final store = await ref.read(printerServiceProvider).storeInfo();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => _ReceiptDialog(sale: s, store: store, allowRefund: allowRefund),
  );
}

/// Chop etish natijalarini foydalanuvchiga ko'rsatish.
Future<void> printAndReport(BuildContext context, WidgetRef ref, SaleWithItems s,
    {PrintTarget? target, bool copy = false}) async {
  final service = ref.read(printerServiceProvider);
  if (!await service.hasAnyPrinter()) {
    if (context.mounted) {
      showMessage(context, 'Printer sozlanmagan — Sozlamalar > Printerlar bo\'limida sozlang', error: true);
    }
    return;
  }
  final results = await service.printReceipt(s, target: target, copy: copy);
  if (!context.mounted) return;
  final failed = results.where((r) => !r.ok).toList();
  if (failed.isEmpty) {
    showMessage(context, 'Chek chop etildi');
  } else {
    showMessage(context, failed.map((f) => '${f.slot}-printer: ${f.error}').join('\n'), error: true);
  }
}

/// Chekni Telegram (yoki boshqa ilova) orqali ulashish.
Future<void> shareReceipt(BuildContext context, WidgetRef ref, SaleWithItems s, ShareFormat f) async {
  final box = context.findRenderObject() as RenderBox?;
  final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
  try {
    final store = await ref.read(printerServiceProvider).storeInfo();
    await ReceiptShare.share(s, store, f, origin: origin);
  } catch (e) {
    if (context.mounted) showMessage(context, 'Ulashib bo\'lmadi: $e', error: true);
  }
}

/// Chekni kompyuterdagi papkaga saqlash (keyin Telegram oynasiga sudrab tashlash mumkin).
Future<void> saveReceiptFile(BuildContext context, WidgetRef ref, SaleWithItems s, ShareFormat f) async {
  try {
    final store = await ref.read(printerServiceProvider).storeInfo();
    final path = await ReceiptShare.saveToFile(s, store, f);
    if (context.mounted) showMessage(context, 'Saqlandi: $path');
  } catch (e) {
    if (context.mounted) showMessage(context, 'Saqlab bo\'lmadi: $e', error: true);
  }
}

/// Bir martalik: oddiy (lazer/A4) printerga tizim oynasi orqali chop etish.
Future<void> printWithSystemDialog(BuildContext context, WidgetRef ref, SaleWithItems s,
    {DocPaper paper = DocPaper.a4, bool copy = false}) async {
  try {
    await ref.read(printerServiceProvider).printWithDialog(s, paper: paper, copy: copy);
  } catch (e) {
    if (context.mounted) showMessage(context, 'Chop etib bo\'lmadi: $e', error: true);
  }
}

/// To'lovdan keyin: chekni mijozga yuborish oynasi (Telegram va boshqalar).
Future<void> showSendReceiptDialog(BuildContext context, WidgetRef ref, SaleWithItems s) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      Future<void> run(Future<void> Function(BuildContext) action) async {
        await action(dialogContext);
        if (dialogContext.mounted) Navigator.of(dialogContext).pop();
      }

      final change = s.sale.changeAmount;
      return AlertDialog(
        icon: const Icon(Icons.check_circle, color: Colors.green, size: 40),
        title: Text('Chek ${s.sale.receiptNo} saqlandi'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Jami: ${Fmt.money(s.sale.total)}${change > 0 ? '   ·   Qaytim: ${Fmt.money(change)}' : ''}',
                  textAlign: TextAlign.center, style: Theme.of(dialogContext).textTheme.titleMedium),
              const SizedBox(height: 6),
              const Text('Chekni mijozga yuborasizmi?', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              if (ReceiptShare.canShareFiles) ...[
                FilledButton.icon(
                  icon: const Icon(Icons.send),
                  label: const Text('Telegram orqali yuborish (rasm)'),
                  onPressed: () => run((c) => shareReceipt(c, ref, s, ShareFormat.image)),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  label: const Text('PDF qilib yuborish'),
                  onPressed: () => run((c) => shareReceipt(c, ref, s, ShareFormat.pdf)),
                ),
              ],
              if (ReceiptShare.canSaveToFolder) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.save_alt),
                  label: const Text('Rasm qilib saqlash (Telegram oynasiga sudrash uchun)'),
                  onPressed: () => run((c) => saveReceiptFile(c, ref, s, ShareFormat.image)),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Yopish (Esc)'),
          ),
        ],
      );
    },
  );
}

/// "Ulashish" tugmasi: Telegram uchun rasm yoki PDF, kompyuterda — faylga saqlash.
class ReceiptShareButton extends ConsumerWidget {
  const ReceiptShareButton({super.key, required this.sale, this.compact = false});
  final SaleWithItems sale;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopupMenuButton<String>(
      tooltip: 'Telegram orqali ulashish',
      onSelected: (v) => switch (v) {
        'img' => shareReceipt(context, ref, sale, ShareFormat.image),
        'pdf' => shareReceipt(context, ref, sale, ShareFormat.pdf),
        'save-img' => saveReceiptFile(context, ref, sale, ShareFormat.image),
        _ => saveReceiptFile(context, ref, sale, ShareFormat.pdf),
      },
      itemBuilder: (_) => [
        if (ReceiptShare.canShareFiles) ...[
          const PopupMenuItem(
            value: 'img',
            child: ListTile(
              leading: Icon(Icons.send),
              title: Text('Telegram / ulashish (rasm)'),
              subtitle: Text('Chek chatda rasm bo\'lib ko\'rinadi'),
            ),
          ),
          const PopupMenuItem(
            value: 'pdf',
            child: ListTile(leading: Icon(Icons.picture_as_pdf_outlined), title: Text('Telegram / ulashish (PDF)')),
          ),
        ],
        if (ReceiptShare.canSaveToFolder) ...[
          const PopupMenuItem(
            value: 'save-img',
            child: ListTile(leading: Icon(Icons.image_outlined), title: Text('Rasm qilib saqlash')),
          ),
          const PopupMenuItem(
            value: 'save-pdf',
            child: ListTile(leading: Icon(Icons.save_alt), title: Text('PDF qilib saqlash')),
          ),
        ],
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.share_outlined),
          if (!compact) ...[const SizedBox(width: 6), const Text('Ulashish')],
        ]),
      ),
    );
  }
}

class _ReceiptDialog extends ConsumerWidget {
  const _ReceiptDialog({required this.sale, required this.store, required this.allowRefund});
  final SaleWithItems sale;
  final StoreInfo store;
  final bool allowRefund;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lines = ReceiptLayout.build(sale, store, width: 42);
    final refunded = sale.sale.status == SaleStatus.refunded.code;
    return AlertDialog(
      title: Text('Chek ${sale.sale.receiptNo}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(child: ReceiptPreview(lines: lines, width: 42, logo: store.logo)),
      ),
      actions: [
        if (allowRefund && !refunded)
          TextButton.icon(
            icon: const Icon(Icons.undo),
            label: const Text('Qaytarish'),
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => _refund(context, ref),
          ),
        ReceiptShareButton(sale: sale),
        PopupMenuButton<Object>(
          tooltip: 'Printer tanlash',
          onSelected: (t) => t is DocPaper
              ? printWithSystemDialog(context, ref, sale, paper: t, copy: true)
              : printAndReport(context, ref, sale, target: t as PrintTarget, copy: true),
          itemBuilder: (_) => [
            for (final t in PrintTarget.values) PopupMenuItem(value: t, child: Text(t.label)),
            const PopupMenuDivider(),
            const PopupMenuItem(value: DocPaper.a4, child: Text('Oddiy printer — A4 (tanlash oynasi)')),
            const PopupMenuItem(value: DocPaper.a5, child: Text('Oddiy printer — A5 (tanlash oynasi)')),
          ],
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.print_outlined), SizedBox(width: 6), Text('Printer...')]),
          ),
        ),
        FilledButton.icon(
          icon: const Icon(Icons.print),
          label: const Text('Qayta chop etish'),
          onPressed: () => printAndReport(context, ref, sale, copy: true),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Yopish')),
      ],
    );
  }

  Future<void> _refund(BuildContext context, WidgetRef ref) async {
    final user = ref.read(authProvider)!;
    var admin = user;
    if (ref.read(currentRoleProvider) != UserRole.admin) {
      final a = await requestAdminApproval(context, ref, reason: 'Chekni qaytarish uchun Admin tasdig\'i kerak');
      if (a == null) return;
      admin = a;
    }
    if (!context.mounted) return;
    final ok = await confirmDialog(context, 'Chekni qaytarish',
        'Chek ${sale.sale.receiptNo} to\'liq qaytariladi, tovarlar omborga qaytadi. Davom etilsinmi?',
        ok: 'Qaytarish', danger: true);
    if (!ok) return;
    try {
      await ref.read(checkoutServiceProvider).refund(sale, admin);
      ref.read(syncServiceProvider).requestSync();
      if (context.mounted) {
        Navigator.pop(context);
        showMessage(context, 'Chek qaytarildi');
      }
    } catch (e) {
      if (context.mounted) showMessage(context, e.toString(), error: true);
    }
  }
}

/// Chek maketini "qog'oz" ko'rinishida chizish (monospace shrift).
class ReceiptPreview extends StatelessWidget {
  const ReceiptPreview({super.key, required this.lines, required this.width, this.logo});
  final List<RLine> lines;
  final int width;

  /// Chek tepasidagi logo (null — ko'rsatilmaydi).
  final Uint8List? logo;

  @override
  Widget build(BuildContext context) {
    const base = TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: Colors.black87, height: 1.3);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFDF7),
        borderRadius: BorderRadius.circular(6),
        boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 6, offset: Offset(0, 2))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (logo != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Image.memory(logo!, height: 90, fit: BoxFit.contain, gaplessPlayback: true),
                ),
              ),
            ),
          for (final l in lines)
            if (l.isSeparator)
              Text('-' * width, style: base, maxLines: 1, overflow: TextOverflow.clip)
            else
              Text(
                l.text,
                textAlign: switch (l.align) {
                  RAlign.left => TextAlign.left,
                  RAlign.center => TextAlign.center,
                  RAlign.right => TextAlign.right,
                },
                style: base.copyWith(
                  fontWeight: l.bold ? FontWeight.bold : FontWeight.normal,
                  fontSize: l.big ? 17 : 12.5,
                ),
              ),
        ],
      ),
    );
  }
}
