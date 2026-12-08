import 'package:flutter/material.dart';

import '../setup/setup.dart';

/// Makes or reverts the system changes Justaboard needs. They stay after the app closes.
class WizardPage extends StatefulWidget {
  const WizardPage({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<WizardPage> createState() => _WizardPageState();
}

class _WizardPageState extends State<WizardPage> {
  final _steps = setupSteps();
  final _status = <SetupStep, StepStatus>{};
  final _errors = <SetupStep, String>{};
  final _busy = <SetupStep>{};

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    for (final s in _steps) {
      final status = await s.check();
      if (mounted) setState(() => _status[s] = status);
    }
  }

  Future<void> _run(SetupStep s, Future<void> Function() action) async {
    setState(() {
      _busy.add(s);
      _errors.remove(s);
    });
    try {
      await action();
    } on Object catch (e) {
      _errors[s] = e.toString();
    }
    final status = await s.check();
    if (mounted) {
      setState(() {
        _busy.remove(s);
        _status[s] = status;
      });
    }
  }

  Future<void> _applyAll() async {
    for (final s in _steps) {
      if (_status[s]?.state == SetupState.needed && !_busy.contains(s)) await _run(s, s.apply);
    }
  }

  bool get _ready => _steps.every((s) => s.optional || _status[s]?.state != SetupState.needed);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final anyNeeded = _status.values.any((s) => s.state == SetupState.needed);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('系統設定', style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 24),
                  Expanded(
                    child: ListView.separated(
                      itemCount: _steps.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) => _StepRow(
                        step: _steps[i],
                        status: _status[_steps[i]],
                        error: _errors[_steps[i]],
                        busy: _busy.contains(_steps[i]),
                        onApply: () => _run(_steps[i], _steps[i].apply),
                        onRevert: () => _run(_steps[i], _steps[i].revert),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      IconButton(tooltip: '重新檢查', onPressed: _refresh, icon: const Icon(Icons.refresh)),
                      const Spacer(),
                      if (anyNeeded) ...[
                        OutlinedButton(onPressed: _busy.isEmpty ? _applyAll : null, child: const Text('全部套用')),
                        const SizedBox(width: 8),
                      ],
                      FilledButton(
                        onPressed: _busy.isEmpty ? widget.onDone : null,
                        child: Text(_ready ? '完成' : '略過'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.step,
    required this.status,
    required this.error,
    required this.busy,
    required this.onApply,
    required this.onRevert,
  });

  final SetupStep step;
  final StepStatus? status;
  final String? error;
  final bool busy;
  final VoidCallback onApply;
  final VoidCallback onRevert;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final state = status?.state;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 32,
            child: busy || state == null
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(
                    switch (state) {
                      SetupState.done => Icons.check_circle,
                      SetupState.needed => Icons.radio_button_unchecked,
                      SetupState.unavailable => Icons.remove_circle_outline,
                    },
                    color: state == SetupState.unavailable ? muted : null,
                  ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(step.optional ? '${step.title}（選用）' : step.title, style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(step.description, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                if (status?.note.isNotEmpty ?? false) ...[
                  const SizedBox(height: 4),
                  Text(status!.note, style: theme.textTheme.bodySmall),
                ],
                if (error != null) ...[
                  const SizedBox(height: 6),
                  SelectableText(error!, style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace')),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (!busy && state == SetupState.needed) FilledButton.tonal(onPressed: onApply, child: const Text('套用')),
          if (!busy && state == SetupState.done && step.canRevert)
            TextButton(onPressed: onRevert, child: const Text('還原')),
        ],
      ),
    );
  }
}
