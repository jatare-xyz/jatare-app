import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/split_tunnel.dart';
import '../state/tunnel.dart';
import '../theme/jatare_theme.dart';
import '../tunnel/jatare_tunnel.dart';
import '../widgets/jatare_widgets.dart';

/// Экран раздельного туннелирования: выбор приложений, которые идут через VPN
/// или мимо него.
class SplitTunnelScreen extends ConsumerStatefulWidget {
  const SplitTunnelScreen({super.key});

  @override
  ConsumerState<SplitTunnelScreen> createState() => _SplitTunnelScreenState();
}

class _SplitTunnelScreenState extends ConsumerState<SplitTunnelScreen> {
  final _searchController = TextEditingController();
  String _query = '';
  bool _showSystem = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    final split = ref.watch(splitTunnelProvider);
    final apps = ref.watch(installedAppsProvider);
    final tunnel = ref.watch(tunnelControllerProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Раздельное туннелирование')),
      body: apps.when(
        loading: () => const JatareLoader(message: 'Загружаем приложения…'),
        error: (e, _) => JatareError(
          message: 'Не удалось получить список приложений',
          onRetry: () => ref.invalidate(installedAppsProvider),
        ),
        data: (list) {
          final filtered = _filter(list);
          return Column(
            children: [
              if (tunnel.isUp) const _ReconnectBanner(),
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                      sliver: SliverList.list(
                        children: [
                          _ModeSelector(
                            mode: split.mode,
                            onChanged: (mode) => ref
                                .read(splitTunnelProvider.notifier)
                                .setMode(mode),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            _modeHint(split.mode),
                            style: TextStyle(
                              color: p.muted,
                              fontSize: 13.5,
                              height: 1.4,
                            ),
                          ),
                          if (split.config.isEmptyInclude) ...[
                            const SizedBox(height: 12),
                            const _WarningCard(
                              text: 'Не выбрано ни одного приложения. Пока список '
                                  'пуст, через VPN пойдёт весь трафик — как будто '
                                  'режим выключен. Добавьте хотя бы одно приложение.',
                            ),
                          ],
                          if (split.mode != SplitTunnelMode.off) ...[
                            const SizedBox(height: 20),
                            _ListHeader(
                              total: filtered.length,
                              selected: split.selected.length,
                              showSystem: _showSystem,
                              onShowSystemChanged: (value) =>
                                  setState(() => _showSystem = value),
                              onClear: split.selected.isEmpty
                                  ? null
                                  : () => ref
                                      .read(splitTunnelProvider.notifier)
                                      .clear(),
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _searchController,
                              onChanged: (value) =>
                                  setState(() => _query = value),
                              decoration: InputDecoration(
                                hintText: 'Поиск приложения',
                                prefixIcon: const Icon(Icons.search_rounded),
                                filled: true,
                                fillColor: p.card,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: BorderSide(color: p.line),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: BorderSide(color: p.line),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],
                        ],
                      ),
                    ),
                    if (split.mode != SplitTunnelMode.off)
                      if (filtered.isEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          sliver: SliverToBoxAdapter(
                            child: Text(
                              'Ничего не найдено',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: p.muted),
                            ),
                          ),
                        )
                      else
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
                          sliver: SliverList.separated(
                            itemCount: filtered.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, index) {
                              final app = filtered[index];
                              return _AppTile(
                                app: app,
                                selected:
                                    split.selected.contains(app.packageName),
                                onToggle: () => ref
                                    .read(splitTunnelProvider.notifier)
                                    .toggle(app.packageName),
                              );
                            },
                          ),
                        )
                    else
                      const SliverPadding(
                        padding: EdgeInsets.only(bottom: 32),
                        sliver: SliverToBoxAdapter(child: SizedBox.shrink()),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  List<AppInfo> _filter(List<AppInfo> list) {
    final query = _query.trim().toLowerCase();
    return list.where((app) {
      if (!_showSystem && app.isSystem) return false;
      if (query.isEmpty) return true;
      return app.label.toLowerCase().contains(query) ||
          app.packageName.toLowerCase().contains(query);
    }).toList();
  }

  String _modeHint(SplitTunnelMode mode) => switch (mode) {
        SplitTunnelMode.off => 'Весь трафик устройства идёт через VPN.',
        SplitTunnelMode.include =>
          'Через VPN идут только выбранные приложения. Остальные — напрямую.',
        SplitTunnelMode.exclude =>
          'Выбранные приложения идут мимо VPN. Все остальные — через VPN.',
      };
}

/// Плашка «настройка применится после переподключения».
class _ReconnectBanner extends ConsumerWidget {
  const _ReconnectBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = JatarePalette.of(context);
    return Container(
      width: double.infinity,
      color: p.tint,
      padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, color: p.onTint, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Туннель подключён. Изменения применятся после переподключения.',
              style: TextStyle(color: p.onTint, fontSize: 13, height: 1.35),
            ),
          ),
          TextButton(
            onPressed: () => _reconnect(ref),
            child: const Text(
              'Переподключить',
              style: TextStyle(color: JatareColors.coral),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _reconnect(WidgetRef ref) async {
    final controller = ref.read(tunnelControllerProvider.notifier);
    await controller.disconnect();
    await controller.connect();
  }
}

/// Переключатель режима: выключено / включающий / исключающий.
class _ModeSelector extends StatelessWidget {
  const _ModeSelector({required this.mode, required this.onChanged});

  final SplitTunnelMode mode;
  final ValueChanged<SplitTunnelMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: p.soft,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: p.line),
      ),
      child: Column(
        children: [
          for (final value in SplitTunnelMode.values) ...[
            _ModeOption(
              label: value.label,
              selected: value == mode,
              onTap: () => onChanged(value),
            ),
            if (value != SplitTunnelMode.values.last) const SizedBox(height: 4),
          ],
        ],
      ),
    );
  }
}

class _ModeOption extends StatelessWidget {
  const _ModeOption({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    return Material(
      color: selected ? JatareColors.coral : Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                size: 18,
                color: selected ? JatareColors.ink : p.muted,
              ),
              const SizedBox(width: 10),
              Text(
                label,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14.5,
                  color: selected ? JatareColors.ink : p.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Заголовок списка: счётчик, тумблер системных, кнопка «Очистить».
class _ListHeader extends StatelessWidget {
  const _ListHeader({
    required this.total,
    required this.selected,
    required this.showSystem,
    required this.onShowSystemChanged,
    required this.onClear,
  });

  final int total;
  final int selected;
  final bool showSystem;
  final ValueChanged<bool> onShowSystemChanged;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('Приложения', style: Theme.of(context).textTheme.titleLarge),
            const Spacer(),
            if (onClear != null)
              TextButton(
                onPressed: onClear,
                child: const Text(
                  'Очистить',
                  style: TextStyle(color: JatareColors.coral),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Выбрано: $selected из $total',
          style: TextStyle(color: p.muted, fontSize: 13),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Switch(
              value: showSystem,
              activeThumbColor: JatareColors.coral,
              onChanged: onShowSystemChanged,
            ),
            const SizedBox(width: 8),
            Text(
              'Показывать системные',
              style: TextStyle(color: p.muted, fontSize: 13.5),
            ),
          ],
        ),
      ],
    );
  }
}

/// Строка приложения с иконкой и чекбоксом.
class _AppTile extends ConsumerWidget {
  const _AppTile({
    required this.app,
    required this.selected,
    required this.onToggle,
  });

  final AppInfo app;
  final bool selected;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = JatarePalette.of(context);
    final icon = ref.watch(appIconProvider(app.packageName));

    return JatareCard(
      onTap: onToggle,
      highlighted: selected,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          _AppIcon(icon: icon, fallback: app.initial),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  app.label,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  app.packageName,
                  style: TextStyle(color: p.muted, fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Icon(
            selected
                ? Icons.check_circle_rounded
                : Icons.circle_outlined,
            color: selected ? JatareColors.coral : p.lineStrong,
            size: 24,
          ),
        ],
      ),
    );
  }
}

/// Иконка приложения: настоящая из системы либо буква-заглушка.
class _AppIcon extends StatelessWidget {
  const _AppIcon({required this.icon, required this.fallback});

  final AsyncValue<Uint8List?> icon;
  final String fallback;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    final bytes = icon.value;
    return Container(
      width: 44,
      height: 44,
      clipBehavior: Clip.antiAlias,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: p.soft,
        borderRadius: BorderRadius.circular(12),
      ),
      child: bytes != null
          ? Image.memory(bytes, width: 44, height: 44, gaplessPlayback: true)
          : Text(
              fallback,
              style: const TextStyle(
                fontFamily: 'InterDisplay',
                fontWeight: FontWeight.w700,
                fontSize: 18,
              ),
            ),
    );
  }
}

/// Предупреждающая плашка.
class _WarningCard extends StatelessWidget {
  const _WarningCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: p.tint,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, color: p.onTint, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: p.onTint, fontSize: 13.5, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
