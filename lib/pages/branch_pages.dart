// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:ETeller
// SPDX-License-Identifier: Apache-2.0

// eTeller branch pages - shift and cash control.
//
// Route: /branch/shift
//
// This page replaces the terminal's client-side session log with the branch
// service's server-generated record. Expected cash is computed by the
// service from the movements IT recorded; the terminal supplies only the
// physical count, and the variance returned is the bank's number - not a
// local tally that a refresh can lose.

import 'package:flutter/material.dart';

import '../app_context.dart';

/// Cashier sessions: open a shift, count out, review the summary.
class BranchShiftPage extends StatefulWidget {
  const BranchShiftPage({super.key});

  @override
  State<BranchShiftPage> createState() => _BranchShiftPageState();
}

class _BranchShiftPageState extends State<BranchShiftPage> {
  List<Map<String, dynamic>> _tellers = const [];
  String? _selectedTellerId;
  Map<String, dynamic>? _session;
  Map<String, dynamic>? _summary;
  bool _loading = true;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ctx = ETellerContextProvider.of(context)!;
    List<Map<String, dynamic>> tellers = const [];
    String? message;
    try {
      final res = await ctx.services!.branch.get('/v1/tellers');
      if (res.isSuccess) {
        tellers = (res.data as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList(growable: false);
      } else {
        message = res.error ?? 'Unable to load tellers';
      }
    } catch (e) {
      message = '$e';
    }
    if (!mounted) return;
    setState(() {
      _tellers = tellers;
      _message = message;
      _loading = false;
    });
  }

  Future<void> _openShift() async {
    final tellerId = _selectedTellerId;
    if (tellerId == null) return;
    setState(() => _busy = true);
    try {
      final ctx = ETellerContextProvider.of(context)!;
      final res =
          await ctx.services!.branch.post('/v1/cashiers/$tellerId/open', body: {});
      if (!mounted) return;
      if (res.isSuccess && res.data is Map<String, dynamic>) {
        setState(() {
          _session = res.data as Map<String, dynamic>;
          _summary = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Shift opened'), duration: Duration(seconds: 3)),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res.error ?? 'Unable to open a shift'),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Count out. The dialog collects a single counted total; a production
  /// terminal would break it into denominations, which the service also
  /// accepts (`counted: [{unit_value, quantity}]`).
  Future<void> _closeShift() async {
    final sessionId = _session?['id']?.toString();
    if (sessionId == null) return;
    final countedController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Count out'),
        content: TextField(
          controller: countedController,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Counted cash',
            helperText: 'Expected cash is computed by the branch service',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Close shift'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final ctx = ETellerContextProvider.of(context)!;
      final res = await ctx.services!.branch.post(
        '/v1/cashiers/$sessionId/close',
        body: {'counted_total': countedController.text.trim()},
      );
      if (!mounted) return;
      if (res.isSuccess) {
        await _loadSummary(sessionId);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res.error ?? 'Unable to close the shift'),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadSummary(String sessionId) async {
    final ctx = ETellerContextProvider.of(context)!;
    final res =
        await ctx.services!.branch.get('/v1/cashiers/$sessionId/shift-summary');
    if (!mounted) return;
    setState(() {
      _summary =
          res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : null;
      _session = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_message != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_message!, textAlign: TextAlign.center),
        ),
      );
    }

    final session = _session;
    final summary = _summary;
    final movements = (summary?['movements'] as List?) ?? const [];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Shift', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                if (session == null)
                  DropdownButtonFormField<String>(
                    initialValue: _selectedTellerId,
                    decoration: const InputDecoration(labelText: 'Teller'),
                    items: [
                      for (final t in _tellers)
                        DropdownMenuItem(
                          value: t['id']?.toString(),
                          child: Text('${t['name'] ?? 'teller'}'),
                        ),
                    ],
                    onChanged: (v) => setState(() => _selectedTellerId = v),
                  )
                else
                  Text('Open session ${session['id']}'),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (session == null)
                      FilledButton.icon(
                        onPressed:
                            _busy || _selectedTellerId == null ? null : _openShift,
                        icon: const Icon(Icons.lock_open),
                        label: const Text('Open shift'),
                      )
                    else
                      FilledButton.icon(
                        onPressed: _busy ? null : _closeShift,
                        icon: const Icon(Icons.lock_outline),
                        label: const Text('Count out & close'),
                      ),
                    TextButton.icon(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Refresh'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (summary != null) ...[
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Shift summary',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text('Expected: ${summary['expected_cash'] ?? '0'}'),
                  Text('Counted: ${summary['counted_cash'] ?? '0'}'),
                  Text('Variance: ${summary['variance'] ?? '0'}'),
                  if (movements.isNotEmpty) const Divider(),
                  for (final m in movements)
                    if (m is Map<String, dynamic>)
                      ListTile(
                        dense: true,
                        title: Text('${m['kind'] ?? ''}'),
                        subtitle: Text(
                          '${m['denomination'] ?? ''} ${m['amount'] ?? ''}',
                        ),
                      ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
