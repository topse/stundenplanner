import 'package:flutter/material.dart';

import '../planner/llm/llm_provider.dart' show LlmTurn;

/// Session transcript of the Planer sidebar's chat (plan.md Item 4): every
/// exchange — user message, rule/edit outcome, streamed Q&A answer, solve
/// outcome — stays visible instead of evaporating into dialogs. In-memory
/// only, owned (and reset) by the sidebar's lifetime; deliberately not
/// persisted (plan.md "out of scope").

/// One transcript entry. Sealed so the renderer stays exhaustive. Entries are
/// immutable; streaming updates *replace* the trailing entry via
/// [TranscriptController.replaceLast] (pass the original [time] so the stamp
/// doesn't drift while streaming).
sealed class ChatEntry {
  ChatEntry({DateTime? time}) : time = time ?? DateTime.now();

  final DateTime time;
}

/// What the user typed, tagged with the intent it was sent under.
class UserChatMessage extends ChatEntry {
  UserChatMessage(this.text, {required this.intentLabel, super.time});

  final String text;
  final String intentLabel;
}

/// Outcome of a "Regel" message: the labels persisted plus how many were
/// skipped as already-existing duplicates.
class RuleResultEntry extends ChatEntry {
  RuleResultEntry({required this.savedLabels, this.skipped = 0, super.time});

  final List<String> savedLabels;
  final int skipped;
}

/// Outcome of an applied "Plan ändern" message.
class EditResultEntry extends ChatEntry {
  EditResultEntry({
    required this.editLabels,
    required this.planned,
    required this.deleted,
    super.time,
  });

  final List<String> editLabels;
  final int planned;
  final int deleted;
}

/// A (possibly still streaming) "Frage" answer.
class AnswerEntry extends ChatEntry {
  AnswerEntry(this.text, {required this.done, super.time});

  final String text;
  final bool done;
}

/// Outcome of a Berechnen run (applied / infeasible / cancelled / nothing).
class SolveResultEntry extends ChatEntry {
  SolveResultEntry(this.message, {required this.success, super.time});

  final String message;
  final bool success;
}

class ErrorEntry extends ChatEntry {
  ErrorEntry(this.message, {super.time});

  final String message;
}

/// Ordered store for the session transcript. A [ChangeNotifier] (not a
/// ValueNotifier of a list) so streaming can mutate in place without copying
/// the list per token.
class TranscriptController extends ChangeNotifier {
  final List<ChatEntry> _entries = [];

  List<ChatEntry> get entries => List.unmodifiable(_entries);
  bool get isEmpty => _entries.isEmpty;

  void add(ChatEntry entry) {
    _entries.add(entry);
    notifyListeners();
  }

  /// Replace the trailing entry (streaming Q&A: each delta swaps the
  /// [AnswerEntry] for a fuller one). Falls back to [add] on an empty list.
  void replaceLast(ChatEntry entry) {
    if (_entries.isEmpty) {
      add(entry);
      return;
    }
    _entries[_entries.length - 1] = entry;
    notifyListeners();
  }

  void clear() {
    _entries.clear();
    notifyListeners();
  }
}

/// Serialize transcript [entries] into LLM conversation history (plan.md
/// Item 6) satisfying the [LlmRequest.history] contract: strictly alternating
/// `user`/`assistant`, starting with `user`, ending with `assistant`.
///
/// Result cards become compact German assistant lines (labels, not JSON);
/// still-streaming answers are skipped. Consecutive same-role turns are
/// merged, then the tail [maxTurns] are taken and the edges trimmed (a
/// leading assistant / trailing user turn would break the alternation once
/// the current user message is appended by the provider).
List<LlmTurn> historyFromEntries(List<ChatEntry> entries, {int maxTurns = 6}) {
  LlmTurn? turnOf(ChatEntry e) => switch (e) {
        UserChatMessage() => (role: 'user', text: e.text),
        RuleResultEntry() => (
            role: 'assistant',
            text: e.savedLabels.isEmpty
                ? 'Keine neue Regel gespeichert.'
                : 'Regeln gespeichert: ${e.savedLabels.join('; ')}',
          ),
        EditResultEntry() => (
            role: 'assistant',
            text: 'Änderungen angewendet: ${e.editLabels.join('; ')}',
          ),
        AnswerEntry() => e.done ? (role: 'assistant', text: e.text) : null,
        SolveResultEntry() => (role: 'assistant', text: e.message),
        ErrorEntry() => (role: 'assistant', text: 'Fehler: ${e.message}'),
      };

  // Map, then merge consecutive same-role turns.
  final merged = <LlmTurn>[];
  for (final e in entries) {
    final t = turnOf(e);
    if (t == null || t.text.trim().isEmpty) continue;
    if (merged.isNotEmpty && merged.last.role == t.role) {
      merged[merged.length - 1] =
          (role: t.role, text: '${merged.last.text}\n${t.text}');
    } else {
      merged.add(t);
    }
  }

  // Tail window first, then trim the edges to honour the contract.
  var window = merged.length <= maxTurns
      ? merged
      : merged.sublist(merged.length - maxTurns);
  while (window.isNotEmpty && window.first.role != 'user') {
    window = window.sublist(1);
  }
  while (window.isNotEmpty && window.last.role != 'assistant') {
    window = window.sublist(0, window.length - 1);
  }
  return window;
}

String _timeLabel(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Renders a [TranscriptController]'s entries as chat-style cards. Meant to
/// sit inside the sidebar's scrollable; it does no scrolling of its own (the
/// sidebar auto-scrolls its outer list on append).
class PlannerTranscript extends StatelessWidget {
  const PlannerTranscript({required this.controller, super.key});

  final TranscriptController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final entries = controller.entries;
        if (entries.isEmpty) {
          return Text(
            'Noch keine Nachrichten in dieser Sitzung.',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final e in entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: _entry(theme, scheme, e),
              ),
          ],
        );
      },
    );
  }

  Widget _entry(ThemeData theme, ColorScheme scheme, ChatEntry e) =>
      switch (e) {
        UserChatMessage() => _userBubble(theme, scheme, e),
        RuleResultEntry() => _card(
            theme,
            scheme,
            icon: Icons.rule,
            color: scheme.primary,
            time: e.time,
            lines: [
              if (e.savedLabels.isEmpty)
                'Keine neue Regel gespeichert.'
              else
                '${e.savedLabels.length} Regel(n) gespeichert:',
              for (final l in e.savedLabels) '• $l',
              if (e.skipped > 0) '${e.skipped} bereits vorhanden.',
            ],
          ),
        EditResultEntry() => _card(
            theme,
            scheme,
            icon: Icons.east,
            color: scheme.primary,
            time: e.time,
            lines: [
              'Plan geändert:',
              for (final l in e.editLabels) '• $l',
              '${e.planned} Stunden platziert/verschoben'
                  '${e.deleted > 0 ? ', ${e.deleted} gelöscht' : ''}.',
            ],
          ),
        AnswerEntry() => _card(
            theme,
            scheme,
            icon: e.done ? Icons.chat_bubble_outline : Icons.more_horiz,
            color: scheme.secondary,
            time: e.time,
            lines: [e.text.isEmpty && !e.done ? '…' : e.text],
          ),
        SolveResultEntry() => _card(
            theme,
            scheme,
            icon: e.success ? Icons.check_circle_outline : Icons.info_outline,
            color: e.success ? scheme.primary : scheme.tertiary,
            time: e.time,
            lines: [e.message],
          ),
        ErrorEntry() => _card(
            theme,
            scheme,
            icon: Icons.error_outline,
            color: scheme.error,
            time: e.time,
            lines: [e.message],
          ),
      };

  Widget _userBubble(ThemeData theme, ColorScheme scheme, UserChatMessage e) =>
      Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 240),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(e.text, style: theme.textTheme.bodyMedium),
              Text(
                '${e.intentLabel} · ${_timeLabel(e.time)}',
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );

  Widget _card(
    ThemeData theme,
    ColorScheme scheme, {
    required IconData icon,
    required Color color,
    required DateTime time,
    required List<String> lines,
  }) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final l in lines)
                    Text(l, style: theme.textTheme.bodySmall),
                  Text(
                    _timeLabel(time),
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
}
