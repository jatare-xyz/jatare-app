import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/update.dart';
import '../theme/jatare_theme.dart';
import 'jatare_widgets.dart';

/// Ненавязчивая плашка «Доступно обновление» сверху экрана.
///
/// Показывается, когда бэкенд сообщил о более свежем релизе на GitHub Releases,
/// и пользователь её не скрыл. По нажатию:
///  * Android — скачивает APK и запускает установку;
///  * Windows — скачивает MSI и запускает установщик;
///  * Linux — открывает страницу скачивания (там выбор формата и установка).
///
/// Плашку можно закрыть («×») — версия запоминается, и плашка не появится, пока
/// предлагается та же версия (выйдет новая — покажется снова).
class UpdateBanner extends ConsumerWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!updateSupported) return const SizedBox.shrink();

    final update = ref.watch(updateProvider);
    if (!update.visible) return const SizedBox.shrink();

    final version = update.release?.version ?? '';
    final p = JatarePalette.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: JatareCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.system_update_rounded,
                    color: JatareColors.coral, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Доступно обновление',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        version.isEmpty
                            ? 'Вышла новая версия приложения.'
                            : 'Вышла версия $version.',
                        style: TextStyle(color: p.muted, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                _DismissButton(
                  onTap: () =>
                      unawaited(ref.read(updateProvider.notifier).dismiss()),
                ),
              ],
            ),
            if (update.error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: p.tint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  update.error!,
                  style: TextStyle(color: p.onTint, fontSize: 13, height: 1.4),
                ),
              ),
            ],
            if (update.downloading) ...[
              const SizedBox(height: 12),
              _ProgressBar(progress: update.progress),
            ],
            const SizedBox(height: 14),
            JatareButton(
              label: _actionLabel(update),
              icon: _actionIcon(),
              loading: update.downloading,
              onPressed: update.downloading
                  ? null
                  : () => _act(ref, update),
            ),
          ],
        ),
      ),
    );
  }

  String _actionLabel(UpdateState update) {
    if (update.downloading) return 'Скачиваем…';
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'Скачать и установить';
      case TargetPlatform.windows:
        return 'Скачать установщик';
      default:
        return 'Открыть страницу скачивания';
    }
  }

  IconData _actionIcon() {
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return Icons.download_rounded;
      case TargetPlatform.windows:
        return Icons.download_rounded;
      default:
        return Icons.open_in_new_rounded;
    }
  }

  Future<void> _act(WidgetRef ref, UpdateState update) async {
    final notifier = ref.read(updateProvider.notifier);
    // На Linux скачивать нечего — ведём на страницу скачивания.
    if (defaultTargetPlatform == TargetPlatform.linux) {
      await notifier.openDownloadPage();
      return;
    }
    await notifier.download();
  }
}

/// Крестик «скрыть плашку».
class _DismissButton extends StatelessWidget {
  const _DismissButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    return InkResponse(
      onTap: onTap,
      radius: 20,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Icon(Icons.close_rounded, size: 18, color: p.muted),
      ),
    );
  }
}

/// Полоса прогресса скачивания.
class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.progress});

  final double? progress;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: LinearProgressIndicator(
        value: progress,
        minHeight: 6,
        backgroundColor: p.soft,
        color: JatareColors.coral,
      ),
    );
  }
}
