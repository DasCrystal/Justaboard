import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/hid_service.dart';
import 'input_surface.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _hid = HidService.instance;
  bool _surfaceOpen = false;
  /// Set when the user leaves the surface, so we don't push it straight back.
  bool _dismissedForThisConnection = false;

  @override
  void initState() {
    super.initState();
    _hid.addListener(_onChange);
  }

  @override
  void dispose() {
    _hid.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (!_hid.connected) _dismissedForThisConnection = false;
    if (_hid.connected && !_surfaceOpen && !_dismissedForThisConnection) _openSurface();
  }

  Future<void> _openSurface() async {
    _surfaceOpen = true;
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => const InputSurface(),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
      ),
    );
    _surfaceOpen = false;
    if (_hid.connected) _dismissedForThisConnection = true;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _hid,
      builder: (context, _) => Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: _Controls(hid: _hid, onOpenSurface: _openSurface),
                    ),
                  ),
                ),
              ),
              _IssueBar(hid: _hid),
            ],
          ),
        ),
      ),
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({required this.hid, required this.onOpenSurface});

  final HidService hid;
  final VoidCallback onOpenSurface;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Justaboard', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 32),
        _Row(
          icon: Icons.edit_outlined,
          label: '觸控筆',
          trailing: Icon(hid.stylus ? Icons.check : Icons.remove, color: hid.stylus ? null : muted),
        ),
        switch (hid.usb) {
          UsbState.none => _Row(icon: Icons.usb, label: 'USB', trailing: Icon(Icons.remove, color: muted)),
          UsbState.waiting => _Row(
              leading: const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              label: '等待主機',
              labelColor: muted,
            ),
          UsbState.connected => _Row(
              icon: Icons.usb,
              label: '已連線',
              trailing: FilledButton(onPressed: onOpenSurface, child: const Text('開始')),
            ),
        },
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({this.icon, this.leading, required this.label, this.labelColor, this.trailing});

  final IconData? icon;
  final Widget? leading;
  final String label;
  final Color? labelColor;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          SizedBox(width: 24, child: Center(child: leading ?? Icon(icon, size: 22))),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(color: labelColor),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Unobtrusive summary of the latest problem; tapping it opens the details.
class _IssueBar extends StatelessWidget {
  const _IssueBar({required this.hid});

  final HidService hid;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final latest = hid.issues.firstOrNull;
    final visible = latest != null && hid.unseenIssues > 0;
    return AnimatedSize(
      duration: const Duration(milliseconds: 150),
      child: !visible
          ? const SizedBox(width: double.infinity)
          : InkWell(
              onTap: () => showIssues(context, hid),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
                ),
                child: Row(
                  children: [
                    Icon(
                      latest.level == IssueLevel.error ? Icons.error_outline : Icons.info_outline,
                      size: 20,
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text(latest.title, overflow: TextOverflow.ellipsis)),
                    if (hid.unseenIssues > 1)
                      Text('${hid.unseenIssues}', style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
                    const SizedBox(width: 4),
                    const Icon(Icons.chevron_right, size: 20),
                  ],
                ),
              ),
            ),
    );
  }
}

Future<void> showIssues(BuildContext context, HidService hid) {
  hid.markIssuesSeen();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.5,
      maxChildSize: 0.9,
      builder: (context, controller) => ListenableBuilder(
        listenable: hid,
        builder: (context, _) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 12, 8),
              child: Row(
                children: [
                  Expanded(child: Text('問題', style: Theme.of(context).textTheme.titleMedium)),
                  IconButton(
                    tooltip: '清除',
                    onPressed: hid.issues.isEmpty ? null : hid.clearIssues,
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.separated(
                controller: controller,
                itemCount: hid.issues.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, i) => _IssueTile(issue: hid.issues[i]),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _IssueTile extends StatelessWidget {
  const _IssueTile({required this.issue});

  final Issue issue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = issue.time;
    String two(int v) => v.toString().padLeft(2, '0');
    return ExpansionTile(
      shape: const Border(),
      leading: Icon(issue.level == IssueLevel.error ? Icons.error_outline : Icons.info_outline),
      title: Text(issue.title),
      subtitle: Text('${two(t.hour)}:${two(t.minute)}:${two(t.second)}'),
      childrenPadding: const EdgeInsets.fromLTRB(24, 0, 12, 16),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SelectableText(
                issue.detail,
                style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
              ),
            ),
            IconButton(
              tooltip: '複製',
              icon: const Icon(Icons.copy, size: 18),
              onPressed: () => Clipboard.setData(ClipboardData(text: '${issue.title}\n${issue.detail}')),
            ),
          ],
        ),
      ],
    );
  }
}
