import 'dart:async';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

import '../../db/repositories/project_settings_repository.dart';
import '../../db/repositories/stunde_repository.dart';
import '../../db/write_conflict.dart';
import '../../models/models.dart';
import '../../widgets/conflict_tolerant_save.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final ProjectSettingsRepository _repo;
  late final StundeRepository _stundeRepo;
  late final Stream<ProjectSettings?> _stream;
  final _schoolYearCtrl = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final db = di<DartCouchDb>();
    _repo = ProjectSettingsRepository(db);
    _stundeRepo = StundeRepository(db);
    unawaited(_ensureSettingsExist());
    _stream = _repo.watch();
  }

  /// Create the singleton settings doc if absent. Two clients opening a
  /// brand-new schuljahr at once can both try to create it; the loser gets a
  /// 409, which is benign — the doc now exists and [watch] delivers it.
  Future<void> _ensureSettingsExist() async {
    try {
      await _repo.ensureExists();
    } catch (e) {
      if (!isRevisionConflict(e)) rethrow;
    }
  }

  @override
  void dispose() {
    _schoolYearCtrl.dispose();
    super.dispose();
  }

  Future<void> _save(ProjectSettings current, ProjectSettings Function(ProjectSettings) mutate) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await saveToleratingConflict(context, () => _repo.update(mutate(current)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggleSaturday(ProjectSettings current, bool value) async {
    if (value == current.includeSaturday) return;
    if (!value) {
      // Going from 6-day to 5-day week: any Stunde on day 6 would fall out of
      // range and crash the SanityChecker. Block until cleared.
      final blockers = await _stundeRepo.countOnDay(6);
      if (!mounted) return;
      if (blockers > 0) {
        await _showBlockerDialog(
          title: 'Samstag enthält Stunden',
          body:
              'Es ${blockers == 1 ? 'gibt' : 'gibt'} noch $blockers '
              '${blockers == 1 ? 'Stunde' : 'Stunden'} am Samstag. '
              'Bitte zuerst verschieben oder löschen, bevor der Samstag '
              'deaktiviert werden kann.',
        );
        return;
      }
    }
    await _save(current, (s) => s.copyWith(includeSaturday: value));
  }

  Future<void> _changeSlotsPerDay(ProjectSettings current, int newSlots) async {
    if (newSlots == current.slotsPerDay) return;
    if (newSlots < current.slotsPerDay) {
      final blockers = await _stundeRepo.countBeyondSlot(newSlots);
      if (!mounted) return;
      if (blockers > 0) {
        await _showBlockerDialog(
          title: 'Späte Stunden vorhanden',
          body:
              'Es ${blockers == 1 ? 'gibt' : 'gibt'} noch $blockers '
              '${blockers == 1 ? 'Stunde' : 'Stunden'} jenseits von Slot '
              '$newSlots. Bitte zuerst verschieben oder löschen, bevor die '
              'Anzahl reduziert werden kann.',
        );
        return;
      }
    }
    await _save(current, (s) => s.copyWith(slotsPerDay: newSlots));
  }

  Future<void> _showBlockerDialog({
    required String title,
    required String body,
  }) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Einstellungen')),
      body: StreamBuilder<ProjectSettings?>(
        stream: _stream,
        builder: (context, snapshot) {
          final settings = snapshot.data;
          if (settings == null) {
            return const Center(child: CircularProgressIndicator());
          }

          // Keep text controller in sync with remote changes, but only
          // when the user hasn't focused / edited it.
          if (_schoolYearCtrl.text != settings.schoolYear &&
              !(_schoolYearFocus.hasFocus)) {
            _schoolYearCtrl.text = settings.schoolYear;
          }

          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              // School year
              TextField(
                controller: _schoolYearCtrl,
                focusNode: _schoolYearFocus,
                decoration: const InputDecoration(
                  labelText: 'Schuljahr',
                  hintText: 'z.B. 2026/27',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (value) {
                  _save(settings, (s) => s.copyWith(schoolYear: value));
                },
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () {
                    _save(settings, (s) => s.copyWith(schoolYear: _schoolYearCtrl.text));
                  },
                  child: const Text('Schuljahr speichern'),
                ),
              ),
              const SizedBox(height: 24),

              // Saturday toggle
              SwitchListTile(
                title: const Text('Samstag einplanen'),
                value: settings.includeSaturday,
                onChanged: (value) => _toggleSaturday(settings, value),
              ),
              const SizedBox(height: 24),

              // Slots per day
              Text(
                'Stunden pro Tag: ${settings.slotsPerDay}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Slider(
                value: settings.slotsPerDay.toDouble(),
                min: 6,
                max: 10,
                divisions: 4,
                label: settings.slotsPerDay.toString(),
                onChanged: (value) {},
                onChangeEnd: (value) =>
                    _changeSlotsPerDay(settings, value.round()),
              ),
            ],
          );
        },
      ),
    );
  }

  final _schoolYearFocus = FocusNode();
}
