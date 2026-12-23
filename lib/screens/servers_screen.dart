import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../state/servers.dart';
import '../theme/jatare_theme.dart';
import '../widgets/jatare_widgets.dart';
import 'home_screen.dart';

/// Экран выбора сервера.
class ServersScreen extends ConsumerWidget {
  const ServersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = JatarePalette.of(context);
    final servers = ref.watch(serversProvider);
    final selected = ref.watch(selectedServerProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Серверы'),
        actions: [
          // Потянуть список вниз можно не на всех платформах (Linux, Windows),
          // поэтому обновление доступно и кнопкой в правом верхнем углу.
          if (servers.isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: JatareColors.coral,
                  ),
                ),
              ),
            )
          else
            IconButton(
              tooltip: 'Обновить',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () => ref.invalidate(serversProvider),
            ),
        ],
      ),
      body: RefreshIndicator(
        color: JatareColors.coral,
        onRefresh: () async => ref.invalidate(serversProvider),
        child: servers.when(
          loading: () => const JatareLoader(message: 'Загружаем серверы…'),
          error: (e, _) => JatareError(
            message: 'Не удалось загрузить список серверов',
            onRetry: () => ref.invalidate(serversProvider),
          ),
          data: (list) {
            if (list.isEmpty) {
              return ListView(
                children: [
                  const SizedBox(height: 120),
                  Center(
                    child: Text(
                      'Нет доступных серверов',
                      style: TextStyle(color: p.muted),
                    ),
                  ),
                ],
              );
            }
            return ListView.separated(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              itemCount: list.length + 1,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      'Серверов: ${list.length}. Сначала онлайн, затем оффлайн, '
                      'затем занятые. Рекомендуемый — первым.',
                      style: TextStyle(color: p.muted, fontSize: 13.5),
                    ),
                  );
                }
                final server = list[index - 1];
                final isSelected = selected?.id == server.id;
                return ServerTile(
                  server: server,
                  selected: isSelected,
                  onTap: server.canSelect
                      ? () {
                          unawaited(
                            ref.read(selectedServerIdProvider.notifier).select(
                                  server.id,
                                ),
                          );
                          context.pop();
                        }
                      : null,
                  trailing: isSelected
                      ? const Icon(
                          Icons.check_circle_rounded,
                          color: JatareColors.coral,
                          size: 22,
                        )
                      : null,
                );
              },
            );
          },
        ),
      ),
    );
  }
}
