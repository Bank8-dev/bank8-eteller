// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:ETeller
// SPDX-License-Identifier: Apache-2.0

// eTeller lending pages - the loan officer's worklist.
//
//   /lending          - applications and loans on the book
//   /collections      - the arrears worklist, worst first
//   /lending-detail   - one loan: schedule, arrears, disbursement, repayment
//
// Everything reads through the BFF proxy on the staff token; the lending
// service enforces the scope and the audited-actor requirement for decisions.

import 'package:flutter/material.dart';

import '../app_context.dart';

String _shortId(Object? id) {
  final s = (id ?? '').toString();
  return s.length >= 8 ? s.substring(0, 8) : s;
}

/// Applications and loans on the book.
class LendingQueuePage extends StatefulWidget {
  const LendingQueuePage({super.key, this.onOpenLoan});

  /// Navigate to a loan's detail page. Supplied by the shell so this page
  /// does not depend on any particular navigation implementation.
  final void Function(String loanId)? onOpenLoan;

  @override
  State<LendingQueuePage> createState() => _LendingQueuePageState();
}

class _LendingQueuePageState extends State<LendingQueuePage> {
  List<Map<String, dynamic>> _loans = const [];
  bool _loading = true;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ctx = ETellerContextProvider.of(context)!;
    String? message;
    List<Map<String, dynamic>> loans = const [];
    try {
      final res = await ctx.services!.lending.get('/v1/loans');
      if (res.isSuccess) {
        loans = (res.data as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList(growable: false);
      } else {
        message = res.error ?? 'Unable to load loans';
      }
    } catch (e) {
      message = '$e';
    }
    if (!mounted) return;
    setState(() {
      _loans = loans;
      _message = message;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: Text('Loan book',
                    style: Theme.of(context).textTheme.titleLarge),
              ),
              IconButton(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                tooltip: 'Refresh',
              ),
            ],
          ),
        ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              _message!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_loans.isEmpty && _message == null)
          const Expanded(
            child: Center(
              child: Text(
                'No loans on the book yet.\nApproved applications appear here\nonce they are opened as loans.',
                textAlign: TextAlign.center,
              ),
            ),
          )
        else
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _loans.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final loan = _loans[i];
                final id = loan['id']?.toString() ?? '';
                final status = (loan['status'] ?? 'unknown').toString();
                final term = loan['term_months'] ?? loan['termMonths'] ?? '?';
                return Card(
                  child: ListTile(
                    leading: const Icon(Icons.account_balance_outlined),
                    title: Text('Loan ${_shortId(id)}'),
                    subtitle: Text(
                      '${loan['denomination'] ?? ''} '
                      '${loan['commitment'] ?? '0'} · $term months',
                    ),
                    trailing: Chip(label: Text(status)),
                    onTap: id.isEmpty ? null : () => widget.onOpenLoan?.call(id),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

/// One loan: schedule, arrears, and the money actions.
class LoanDetailPage extends StatefulWidget {
  const LoanDetailPage({super.key, required this.loanId});

  final String loanId;

  @override
  State<LoanDetailPage> createState() => _LoanDetailPageState();
}

class _LoanDetailPageState extends State<LoanDetailPage> {
  Map<String, dynamic>? _loan;
  List<Map<String, dynamic>> _schedule = const [];
  Map<String, dynamic>? _arrears;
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
    Map<String, dynamic>? loan;
    List<Map<String, dynamic>> schedule = const [];
    Map<String, dynamic>? arrears;
    String? message;
    try {
      final loanRes =
          await ctx.services!.lending.get('/v1/loans/${widget.loanId}');
      if (loanRes.isSuccess && loanRes.data is Map<String, dynamic>) {
        loan = loanRes.data as Map<String, dynamic>;
      } else {
        message = loanRes.error ?? 'Unable to load the loan';
      }
      final scheduleRes =
          await ctx.services!.lending.get('/v1/loans/${widget.loanId}/schedule');
      if (scheduleRes.isSuccess) {
        schedule = (scheduleRes.data as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList(growable: false);
      }
      final arrearsRes =
          await ctx.services!.lending.get('/v1/loans/${widget.loanId}/arrears');
      if (arrearsRes.isSuccess && arrearsRes.data is Map<String, dynamic>) {
        arrears = arrearsRes.data as Map<String, dynamic>;
      }
    } catch (e) {
      message = '$e';
    }
    if (!mounted) return;
    setState(() {
      _loan = loan;
      _schedule = schedule;
      _arrears = arrears;
      _message = message;
      _loading = false;
    });
  }

  /// Disburse or repay. Both are ledger postings under the hood: the
  /// service enforces commitment, limits and idempotency, so the terminal
  /// only collects the amount and the counterparty account.
  Future<void> _move(String kind) async {
    final amountController = TextEditingController();
    final accountController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title:
            Text(kind == 'disburse' ? 'Disburse principal' : 'Capture repayment'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: amountController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Amount'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: accountController,
              decoration: InputDecoration(
                labelText: kind == 'disburse'
                    ? 'Destination account id'
                    : 'Source account id',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    final body = kind == 'disburse'
        ? {
            'amount': amountController.text.trim(),
            'destination_account_id': accountController.text.trim(),
          }
        : {
            'amount': amountController.text.trim(),
            'source_account_id': accountController.text.trim(),
          };
    try {
      final ctx = ETellerContextProvider.of(context)!;
      final res = await ctx.services!.lending
          .post('/v1/loans/${widget.loanId}/$kind', body: body);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res.isSuccess
                ? (kind == 'disburse'
                    ? 'Principal disbursed'
                    : 'Repayment captured')
                : (res.error ?? 'Refused by the lending service'),
          ),
          duration: const Duration(seconds: 4),
        ),
      );
      if (res.isSuccess) await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final loan = _loan;
    if (loan == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_message ?? 'Loan not found.', textAlign: TextAlign.center),
        ),
      );
    }
    final overdue = _arrears?['days_overdue'];
    final arrearsAmount = _arrears?['amount']?.toString() ?? '0';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Loan ${_shortId(widget.loanId)}',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text('Status: ${loan['status'] ?? 'unknown'}'),
                  Text(
                    'Commitment: ${loan['denomination'] ?? ''} '
                    '${loan['commitment'] ?? '0'}',
                  ),
                  Text(
                    'Disbursed: '
                    '${loan['principal_disbursed'] ?? loan['principalDisbursed'] ?? '0'}',
                  ),
                  if (overdue is int && overdue > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Chip(
                        avatar: const Icon(Icons.warning_amber_rounded, size: 18),
                        label: Text('Arrears $arrearsAmount · $overdue days'),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _busy ? null : () => _move('disburse'),
                        icon: const Icon(Icons.arrow_outward),
                        label: const Text('Disburse'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _busy ? null : () => _move('repay'),
                        icon: const Icon(Icons.south_west),
                        label: const Text('Repayment'),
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
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text('Schedule', style: Theme.of(context).textTheme.titleSmall),
        ),
        Expanded(
          child: _schedule.isEmpty
              ? const Center(child: Text('This loan has no active schedule.'))
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _schedule.length,
                  itemBuilder: (context, i) {
                    final p = _schedule[i];
                    return ListTile(
                      dense: true,
                      leading: CircleAvatar(
                        child: Text('${p['period_no'] ?? i + 1}'),
                      ),
                      title: Text('Due ${p['due_date'] ?? ''}'),
                      subtitle: Text(
                        'Principal ${p['principal_due'] ?? '0'} · '
                        'paid ${p['principal_paid'] ?? '0'}',
                      ),
                      trailing: Chip(label: Text('${p['status'] ?? ''}')),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// The arrears worklist - loans in delinquency, worst first.
class CollectionsQueuePage extends StatefulWidget {
  const CollectionsQueuePage({super.key, this.onOpenLoan});

  final void Function(String loanId)? onOpenLoan;

  @override
  State<CollectionsQueuePage> createState() => _CollectionsQueuePageState();
}

class _CollectionsQueuePageState extends State<CollectionsQueuePage> {
  List<Map<String, dynamic>> _entries = const [];
  bool _loading = true;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ctx = ETellerContextProvider.of(context)!;
    List<Map<String, dynamic>> entries = const [];
    String? message;
    try {
      final res = await ctx.services!.lending.get('/v1/collections/queue');
      if (res.isSuccess) {
        entries = (res.data as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList(growable: false);
      } else {
        message = res.error ?? 'Unable to load the queue';
      }
    } catch (e) {
      message = '$e';
    }
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _message = message;
      _loading = false;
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
    if (_entries.isEmpty) {
      return const Center(
        child: Text(
          'Nothing in arrears.\nEvery scheduled installment is up to date.',
          textAlign: TextAlign.center,
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _entries.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final e = _entries[i];
        final id = (e['loan_id'] ?? '').toString();
        return ListTile(
          leading: CircleAvatar(
            backgroundColor: Theme.of(context).colorScheme.errorContainer,
            child: Text('${e['days_overdue'] ?? 0}'),
          ),
          title: Text('Loan ${_shortId(id)}'),
          subtitle: Text(
            'Outstanding ${e['denomination'] ?? ''} ${e['arrears_amount'] ?? '0'}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: id.isEmpty ? null : () => widget.onOpenLoan?.call(id),
        );
      },
    );
  }
}
