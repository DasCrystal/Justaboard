import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:justaboard/services/layout.dart';

import '../icons/icon_search.dart';
import '../services/app_state.dart';
import '../services/engine.dart';
import '../services/shell.dart';
import 'layout_editor.dart';
import 'wizard_page.dart';

/// Connection status, input switches and the panel profiles.
class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.state, required this.shell, required this.icons});

  final AppState state;
  final Shell shell;
  final Future<IconIndex> icons;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([state, state.engine]),
      builder: (context, _) {
        final config = state.config;
        return Scaffold(
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: ListView(
                  padding: const EdgeInsets.all(32),
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text('Justaboard', style: Theme.of(context).textTheme.headlineSmall)),
                        PopupMenuButton<String>(
                          onSelected: (v) => switch (v) {
                            'setup' => _openWizard(context),
                            'logs' => _showLogs(context),
                            _ => shell.quit(),
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'setup', child: Text('系統設定')),
                            PopupMenuItem(value: 'logs', child: Text('記錄')),
                            PopupMenuItem(value: 'quit', child: Text('結束')),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _Status(engine: state.engine),
                    const SizedBox(height: 24),
                    _Section('輸入'),
                    SwitchListTile(
                      secondary: const Icon(Icons.touch_app_outlined),
                      title: const Text('觸控板'),
                      value: config.touchpad,
                      onChanged: (v) {
                        config.touchpad = v;
                        state.changed();
                      },
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.edit_outlined),
                      title: const Text('手寫筆'),
                      value: config.pen,
                      onChanged: (v) {
                        config.pen = v;
                        state.changed();
                      },
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.bolt),
                      title: const Text('效能模式'),
                      subtitle: const Text('較低延遲，較耗電'),
                      value: config.performance,
                      onChanged: (v) {
                        config.performance = v;
                        state.changed();
                      },
                    ),
                    const SizedBox(height: 24),
                    _Section('快捷面板'),
                    for (var i = 0; i < config.profiles.length; i++)
                      _ProfileTile(
                        profile: config.profiles[i],
                        onEdit: () => _openEditor(context, i),
                        onRename: () => _rename(context, config.profiles[i]),
                        onDelete: config.profiles.length > 1
                            ? () {
                                config.profiles.removeAt(i);
                                state.changed();
                              }
                            : null,
                        onMoveUp: i > 0
                            ? () {
                                config.profiles.insert(i - 1, config.profiles.removeAt(i));
                                state.changed();
                              }
                            : null,
                      ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        icon: const Icon(Icons.add),
                        label: const Text('新增設定檔'),
                        onPressed: () async {
                          final name = await _askName(context, '');
                          if (name == null) return;
                          config.profiles.add(Profile(name));
                          await state.changed();
                          if (context.mounted) _openEditor(context, config.profiles.length - 1);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _openEditor(BuildContext context, int index) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => LayoutEditor(state: state, index: index, icons: icons)),
    );
  }

  void _openWizard(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (c) => WizardPage(onDone: () => Navigator.of(c).pop())),
    );
  }

  Future<void> _rename(BuildContext context, Profile p) async {
    final name = await _askName(context, p.name);
    if (name == null) return;
    p.name = name;
    await state.changed();
  }

  Future<String?> _askName(BuildContext context, String initial) {
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (c) {
        void submit() {
          final v = controller.text.trim();
          if (v.isNotEmpty) Navigator.pop(c, v);
        }

        return AlertDialog(
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(labelText: '名稱'),
            onSubmitted: (_) => submit(),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(onPressed: submit, child: const Text('確定')),
          ],
        );
      },
    ).whenComplete(controller.dispose);
  }

  void _showLogs(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('記錄'),
        content: SizedBox(
          width: 640,
          height: 400,
          child: ListenableBuilder(
            listenable: state.engine,
            builder: (context, _) => SelectableText(
              state.engine.logs.join('\n'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: state.engine.logs.join('\n'))),
            child: const Text('複製'),
          ),
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('關閉')),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text(title, style: Theme.of(context).textTheme.labelLarge),
      );
}

class _Status extends StatelessWidget {
  const _Status({required this.engine});

  final Engine engine;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final (IconData icon, String text) = !engine.running
        ? (Icons.error_outline, '引擎未執行')
        : switch (engine.state) {
            DeviceState.none => (Icons.usb_off, '未連接平板'),
            DeviceState.waiting => (Icons.hourglass_empty, '等待平板上的 Justaboard'),
            DeviceState.connected => (Icons.usb, '已連線'),
          };
    return ListTile(
      leading: Icon(icon),
      title: Text(text),
      subtitle: engine.device.isEmpty || engine.state == DeviceState.none
          ? null
          : Text(engine.device, style: TextStyle(color: muted)),
      trailing: engine.running ? null : TextButton(onPressed: engine.start, child: const Text('啟動')),
    );
  }
}

class _ProfileTile extends StatelessWidget {
  const _ProfileTile({
    required this.profile,
    required this.onEdit,
    required this.onRename,
    this.onDelete,
    this.onMoveUp,
  });

  final Profile profile;
  final VoidCallback onEdit;
  final VoidCallback onRename;
  final VoidCallback? onDelete;
  final VoidCallback? onMoveUp;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.dashboard_outlined),
      title: Text(profile.name),
      subtitle: Text('${profile.tiles.length} 個動態磚 · ${profile.columns} 欄'),
      onTap: onEdit,
      trailing: PopupMenuButton<VoidCallback>(
        onSelected: (f) => f(),
        itemBuilder: (_) => [
          PopupMenuItem(value: onEdit, child: const Text('編輯版面')),
          PopupMenuItem(value: onRename, child: const Text('重新命名')),
          if (onMoveUp != null) PopupMenuItem(value: onMoveUp, child: const Text('上移')),
          if (onDelete != null) PopupMenuItem(value: onDelete, child: const Text('刪除')),
        ],
      ),
    );
  }
}
