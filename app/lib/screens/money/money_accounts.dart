part of 'money_home.dart';

const _accountTypes = ['Savings', 'Current', 'Personal wallet', 'Merchant wallet', 'Agent wallet', 'Cash', 'Other'];
const _loanTypes = ['Bank Loan', 'Personal Loan', 'MFI / NGO', 'Other'];

/// Days from today to a `yyyy-mm-dd` date (negative = overdue), or null.
int? _daysUntil(Object? ymd) {
  final d = DateTime.tryParse('${ymd ?? ''}');
  if (d == null) return null;
  final now = DateTime.now();
  return d.difference(DateTime(now.year, now.month, now.day)).inDays;
}

String _dueText(Object? ymd) => switch (_daysUntil(ymd)) {
  null => _t('no date set', 'তারিখ নেই'),
  < 0 && final n => _t('${-n} days late', '${-n} দিন পেরিয়ে গেছে'),
  0 => _t('today', 'আজ'),
  1 => _t('tomorrow', 'আগামীকাল'),
  final n => _t('$ymd · in $n days', '$ymd · $n দিন বাকি'),
};

Color _dueColor(Object? ymd) => switch (_daysUntil(ymd)) {
  null => Zinc.muted,
  final n when n < 0 => _red,
  final n when n <= 7 => _amber,
  _ => Zinc.muted,
};

double _num(Object? v) => (v as num?)?.toDouble() ?? double.tryParse('${v ?? ''}') ?? 0;

/// Interest part of one installment on a reducing balance: what is still owed × yearly rate ÷ 12.
double loanInterestPart(double owed, double ratePct) => (owed * ratePct / 1200).roundToDouble();

/// Money → Accounts: every account with its bank details, loans with their next installment, and dues.
extension _AccountsTab on _MoneyHomeState {
  Map<String, dynamic> _details(String account) => ((_book['details'] as Map?)?[account] as Map?)?.cast<String, dynamic>() ?? const {};
  List<Map<String, dynamic>> get _loans => ((_book['loans'] as List?) ?? []).cast<Map<String, dynamic>>();
  List<Map<String, dynamic>> _dues(String side) => (((_book['dues'] as Map?)?[side] as List?) ?? []).cast<Map<String, dynamic>>();

  Widget _accountsTab(bool compact) {
    final o = _ov!;
    final loansLeft = _loans.fold(0.0, (s, l) => s + _num(l['outstanding_balance']));
    final today = DateUtils.dateOnly(DateTime.now());
    final soon = _bills.where((b) => (DateTime.tryParse(b.nextDueDate ?? '')?.difference(today).inDays ?? 99) < 30).toList();
    final soonSum = soon.fold(0.0, (s, b) => s + b.amount);
    final assets = o.totalLiquid + o.totalReceivable, liabilities = loansLeft + o.totalPayable;

    Widget accountRow(FinancialAccountItem a) => MRow(
      key: ValueKey('acct_${a.account}'),
      leading: mLogo(a.name, _kindColor(this, a), icon: _kindIcon(this, a)),
      title: a.name,
      subtitle: _detailLine(a),
      subtitleColor: _details(a.account).isEmpty ? Zinc.accent : null,
      trailing: Text(
        tk(a.balance),
        style: TextStyle(color: a.balance < 0 ? _red : Zinc.text, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
      ),
      onTap: () async {
        await _push(context, _AccountPage(home: this, account: a));
        await _load();
      },
    );
    Widget addButton(String label, VoidCallback onTap) => TextButton.icon(
      style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
      onPressed: onTap,
      icon: const Icon(Icons.add, size: 16),
      label: Text(label),
    );
    Widget kind(String title, List<FinancialAccountItem> list) => Column(
      children: [
        mSection(title, count: '${list.length} · ${tk(list.fold(0.0, (s, a) => s + a.balance))}'),
        mList([for (final a in list) accountRow(a)], empty: mLabel(_t('None yet.', 'এখনো নেই।'))),
      ],
    );

    final overview = MCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        _t('TOTAL BALANCE', 'মোট টাকা'),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Zinc.muted, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 1.6),
                      ),
                    ),
                    InfoDot(
                      title: _t('Money we hold', 'আমাদের টাকা'),
                      text: _t(
                        'Every place money is kept: cash boxes, bank accounts, bKash/Nagad wallets. "What we own" adds what customers owe us; "What we owe" is loans plus supplier dues. Tap an account for its details, balance chart and movements.',
                        'যেখানে যেখানে টাকা রাখা: ক্যাশ, ব্যাংক, বিকাশ/নগদ। "আমাদের সম্পদ" = টাকা + কাস্টমারের বাকি; "আমাদের দেনা" = ঋণ + সরবরাহকারীর পাওনা। অ্যাকাউন্ট চাপলে বিস্তারিত দেখবেন।',
                      ),
                    ),
                  ],
                ),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Zinc.text,
                  side: BorderSide(color: Zinc.border),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => _add(MoneyEntry.move),
                icon: const Icon(Icons.swap_horiz, size: 16),
                label: Text(_t('Move money', 'টাকা স্থানান্তর')),
              ),
            ],
          ),
          mBig(tk(o.totalLiquid), size: compact ? 32 : 38),
          if (soon.isNotEmpty)
            Text.rich(
              TextSpan(
                style: TextStyle(color: Zinc.muted, fontSize: 12),
                children: [
                  TextSpan(text: _t('Projected ', 'বিল দেওয়ার পর ')),
                  TextSpan(
                    text: tk(o.totalLiquid - soonSum),
                    style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
                  ),
                  TextSpan(text: _t(' · after ${soon.length} bills in the next 30 days', ' · আগামী ৩০ দিনে ${soon.length}টি বিল')),
                ],
              ),
            ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: mMetric(_t('What we own', 'আমাদের সম্পদ'), tk(assets), color: _green)),
              Expanded(child: mMetric(_t('What we owe', 'আমাদের দেনা'), tk(liabilities), color: _red)),
              Expanded(child: mMetric(_t('Net', 'নিট'), tk(assets - liabilities))),
            ],
          ),
        ],
      ),
    );

    Widget loanRow(Map<String, dynamic> l) {
      final principal = _num(l['principal_amount']), owed = _num(l['outstanding_balance']);
      final rate = _num(l['interest_rate_pct']), emi = _num(l['monthly_emi']);
      final paid = principal <= 0 ? 0.0 : ((principal - owed) / principal).clamp(0.0, 1.0);
      final proj = loanProjection(owed, rate, emi);
      return MRow(
        leading: mLogo('${l['lender']}', _violet, icon: Icons.credit_score),
        title: '${l['loan_title']}',
        subtitle: [
          '${l['lender']}',
          if (rate > 0) '${rate.toStringAsFixed(rate % 1 == 0 ? 0 : 1)}%',
          if (emi > 0) '${tk(emi)}/${_t('mo', 'মাস')}',
          '${_t('next', 'পরের')} ${_dueText(l['next_due_date']).split(' · ').last}',
        ].join(' · '),
        subtitleColor: _dueColor(l['next_due_date']) == Zinc.muted ? null : _dueColor(l['next_due_date']),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            mAmount(tk(owed), sub: '${_t('of', 'মোট')} ${tkShort(principal)}'),
            const SizedBox(width: 8),
            SizedBox(
              height: 30,
              child: OutlinedButton(
                key: ValueKey('pay_loan_${l['name']}'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  side: BorderSide(color: Zinc.border),
                ),
                onPressed: () => _payInstallment(l),
                child: Text(_t('Pay', 'দিন'), style: const TextStyle(fontSize: 12)),
              ),
            ),
          ],
        ),
        bottom: Column(
          children: [
            mProgress(paid),
            const SizedBox(height: 5),
            Row(
              children: [
                Text(
                  '${(paid * 100).round()}% ${_t('paid', 'শোধ')}',
                  style: TextStyle(color: _green, fontSize: 11, fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    proj == null
                        ? (emi > 0 && rate > 0 ? _t('installment below interest', 'কিস্তি সুদের চেয়ে কম') : '')
                        : '${proj.months} ${_t('mo left', 'মাস বাকি')} · ${_t('done', 'শেষ')} ${_monthName(proj.payoff)} ${proj.payoff.year}',
                    textAlign: TextAlign.end,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: proj == null ? _red : Zinc.muted, fontSize: 11, fontFeatures: Zinc.tabular),
                  ),
                ),
              ],
            ),
          ],
        ),
        onTap: () async {
          await _push(context, _LoanPage(home: this, loan: l));
          await _load();
        },
      );
    }

    Widget dueRow(Map<String, dynamic> p, bool customer) => MRow(
      key: ValueKey('due_${p['party']}'),
      leading: mLogo('${p['party']}', customer ? _green : _blue),
      title: '${p['party']}',
      subtitle: '${p['memos']} ${_t('memos', 'মেমো')} · ${_t('oldest', 'পুরোনো')} ${p['oldest_due'] ?? ''}',
      trailing: mAmount(
        tk(_num(p['amount'])),
        sub: customer ? _t('tap to collect', 'নিতে চাপুন') : _t('tap to pay', 'দিতে চাপুন'),
        color: customer ? _green : _red,
      ),
      onTap: () => _settleDue('${p['party']}', _num(p['amount']), customer: customer),
    );

    final left = [
      overview,
      kind(_t('Cash', 'নগদ'), o.cashAccounts),
      kind(_t('Bank', 'ব্যাংক'), o.bankAccounts),
      kind(_t('Wallets', 'ওয়ালেট'), o.walletAccounts),
      Align(
        alignment: Alignment.centerLeft,
        child: addButton(_t('Add bank, bKash/Nagad or cash box', 'ব্যাংক, বিকাশ/নগদ বা ক্যাশ বাক্স যোগ করুন'), _addAccount),
      ),
      if (o.hiddenAccounts.isNotEmpty) ...[
        mSection(
          _t('Hidden', 'লুকানো'),
          count: '${o.hiddenAccounts.length} · ${tk(o.hiddenAccounts.fold(0.0, (s, a) => s + a.balance))} ${_t('not counted', 'হিসাবের বাইরে')}',
          action: TextButton(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: _toggleShowHidden,
            child: Text(_showHidden ? _t('Fold', 'বন্ধ') : _t('Show', 'দেখুন')),
          ),
        ),
        if (_showHidden) mList([for (final a in o.hiddenAccounts) accountRow(a)]),
      ],
    ];
    final right = [
      mSection(
        _t('Loans', 'ঋণ'),
        count: _loans.isEmpty ? null : '${_loans.length} · ${tk(loansLeft)}',
        action: addButton(_t('Add loan', 'ঋণ যোগ'), () => _loanForm()),
      ),
      mList([for (final l in _loans) loanRow(l)], empty: mLabel(_t('No loans. Add bank, NGO or family loans here.', 'কোনো ঋণ নেই।'))),
      mSection(_t('Customers owe us', 'কাস্টমারের বাকি'), count: tk(o.totalReceivable)),
      mList([for (final p in _dues('customers').take(10)) dueRow(p, true)], empty: mLabel(_t('Nothing due.', 'কোনো বাকি নেই।'))),
      mSection(_t('We owe suppliers', 'সরবরাহকারীর পাওনা'), count: tk(o.totalPayable)),
      mList([for (final p in _dues('suppliers').take(10)) dueRow(p, false)], empty: mLabel(_t('Nothing due.', 'কোনো বাকি নেই।'))),
    ];
    return ListView(
      padding: EdgeInsets.fromLTRB(compact ? 12 : 20, compact ? 12 : 20, compact ? 12 : 20, 96),
      children: compact
          ? [...left, ...right]
          : [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Column(children: left)),
                  const SizedBox(width: 20),
                  Expanded(child: Column(children: right)),
                ],
              ),
            ],
    );
  }

  String _detailLine(FinancialAccountItem a) {
    final d = _details(a.account);
    final no = '${d['account_number'] ?? ''}';
    final parts = [
      '${d['bank_name'] ?? ''}',
      '${d['branch'] ?? ''}',
      if (no.isNotEmpty) '••${no.substring(no.length > 4 ? no.length - 4 : 0)}',
    ].where((p) => p.isNotEmpty);
    return parts.isEmpty ? _t('Tap to add account number & details', 'অ্যাকাউন্ট নম্বর ও বিবরণ যোগ করুন') : parts.join(' · ');
  }

  Future<void> _editDetails(FinancialAccountItem a) async {
    final d = _details(a.account);
    final c = {
      for (final f in ['bank_name', 'branch', 'account_number', 'holder_name', 'notes']) f: TextEditingController(text: '${d[f] ?? ''}'),
    };
    var type = '${d['account_type'] ?? ''}';
    String? err;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false, // not closed by a stray tap while money is being saved
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          backgroundColor: Zinc.raised,
          title: Text(a.name, style: TextStyle(color: Zinc.text)),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _field(c['bank_name']!, _t('Bank / provider, e.g. Pubali Bank, bKash', 'ব্যাংক / প্রতিষ্ঠান'), autofocus: true),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(child: _field(c['account_number']!, _t('Account / wallet number', 'অ্যাকাউন্ট / ওয়ালেট নম্বর'))),
                      const SizedBox(width: 12),
                      Expanded(child: _field(c['branch']!, _t('Branch', 'শাখা'))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _field(c['holder_name']!, _t('Account holder name', 'অ্যাকাউন্টধারীর নাম')),
                  const SizedBox(height: 12),
                  Wrap(spacing: 6, runSpacing: 6, children: [for (final t in _accountTypes) _chip(t, type == t, () => set(() => type = type == t ? '' : t))]),
                  const SizedBox(height: 12),
                  _field(c['notes']!, _t('Notes (card limit, who has the cheque book…)', 'নোট')),
                  if (err != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(err!, style: TextStyle(color: _red)),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Cancel', 'বাতিল'))),
            FilledButton(
              key: const ValueKey('save_account_details'),
              style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
              onPressed: () => guarded('money_accounts:331', () async {
                try {
                  await _api.saveAccountDetails(a.account, {for (final e in c.entries) e.key: e.value.text.trim(), 'account_type': type});
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  set(() => err = e.toString().replaceAll('Exception: ', ''));
                }
              }),
              child: Text(_t('Save', 'সংরক্ষণ')),
            ),
          ],
        ),
      ),
    );
    if (ok == true) await _load();
  }

  Future<void> _payInstallment(Map<String, dynamic> l) async {
    final owed = _num(l['outstanding_balance']), rate = _num(l['interest_rate_pct']);
    final emi = _num(l['monthly_emi']);
    final amount = TextEditingController(text: emi > 0 ? formatBdAmountText(emi.toStringAsFixed(0)) : '');
    final interest = TextEditingController(text: rate > 0 ? formatBdAmountText(loanInterestPart(owed, rate).toStringAsFixed(0)) : '');
    String? from = _accounts.isEmpty ? null : _accounts.first.account;
    String? err;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false, // not closed by a stray tap while money is being saved
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          return AlertDialog(
            backgroundColor: Zinc.raised,
            title: Text('${_t('Pay installment', 'কিস্তি দিন')} — ${l['loan_title']}', style: TextStyle(color: Zinc.text)),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_t('Still owed', 'বাকি')} ${tk(owed)}',
                      style: TextStyle(color: Zinc.muted, fontFeatures: Zinc.tabular),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(child: _field(amount, _t('Paid now', 'এখন দিলাম'), money: true, autofocus: true)),
                        const SizedBox(width: 12),
                        Expanded(child: _field(interest, _t('of which interest', 'এর মধ্যে সুদ'), money: true)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ListenableBuilder(
                      listenable: Listenable.merge([amount, interest]),
                      builder: (_, _) => Text(
                        '${_t('Loan goes down by', 'ঋণ কমবে')} ${tk((parseBdAmount(amount.text) - parseBdAmount(interest.text)).clamp(0, double.infinity))}'
                        '${rate > 0 ? ' · ${_t('interest guessed from', 'সুদ হিসাব')} ${rate.toStringAsFixed(1)}%' : ''}',
                        style: TextStyle(color: Zinc.muted, fontSize: 12, fontFeatures: Zinc.tabular),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(_t('Paid from', 'কোথা থেকে'), style: TextStyle(color: Zinc.muted, fontSize: 12)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [for (final a in _accounts) _chip('${a.name}  ${tk(a.balance)}', from == a.account, () => set(() => from = a.account))],
                    ),
                    if (err != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(err!, style: TextStyle(color: _red)),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Cancel', 'বাতিল'))),
              FilledButton(
                key: const ValueKey('confirm_loan_payment'),
                style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
                onPressed: () => guarded('money_accounts:412', () async {
                  final t = parseBdAmount(amount.text), i = parseBdAmount(interest.text);
                  if (t <= 0 || i < 0 || i > t || from == null) {
                    set(() => err = _t('Enter the amount paid; interest cannot be more than that.', 'টাকার পরিমাণ লিখুন; সুদ মোটের বেশি হতে পারে না।'));
                    return;
                  }
                  try {
                    await _api.recordLoanEmi(loanRecordId: '${l['name']}', principalAmount: t - i, interestAmount: i, paymentAccount: from);
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  } catch (e) {
                    set(() => err = e.toString().replaceAll('Exception: ', ''));
                  }
                }),
                child: Text(_t('Pay', 'পরিশোধ')),
              ),
            ],
          );
        },
      ),
    );
    if (ok == true) await _load();
  }

  /// Add a loan, or edit an existing one's details (amounts then change only through installments).
  Future<void> _loanForm({Map<String, dynamic>? loan}) async {
    final isNew = loan == null;
    String v(String k) => '${loan?[k] ?? ''}';
    String money(String k) => isNew || _num(loan[k]) == 0 ? '' : formatBdAmountText(_num(loan[k]).toStringAsFixed(0));
    final title = TextEditingController(text: v('loan_title'));
    final lender = TextEditingController(text: v('lender'));
    final principal = TextEditingController(text: money('principal_amount'));
    final owed = TextEditingController();
    final rate = TextEditingController(text: isNew || _num(loan['interest_rate_pct']) == 0 ? '' : v('interest_rate_pct'));
    final emi = TextEditingController(text: money('monthly_emi'));
    final months = TextEditingController(text: isNew || _num(loan['tenure_months']) == 0 ? '' : v('tenure_months'));
    final notes = TextEditingController(text: v('notes'));
    var type = isNew ? 'Bank Loan' : v('loan_type');
    var next = v('next_due_date');
    String? into; // null = taken earlier
    String? err;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false, // not closed by a stray tap while money is being saved
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          backgroundColor: Zinc.raised,
          title: Text(isNew ? _t('Add a loan', 'ঋণ যোগ করুন') : v('loan_title'), style: TextStyle(color: Zinc.text)),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: _field(title, _t('Loan name, e.g. Shop expansion', 'ঋণের নাম'), autofocus: isNew)),
                      const SizedBox(width: 12),
                      Expanded(child: _field(lender, _t('From whom (bank, NGO, person)', 'কার কাছ থেকে'))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(spacing: 6, runSpacing: 6, children: [for (final t in _loanTypes) _chip(t, type == t, () => set(() => type = t))]),
                  const SizedBox(height: 12),
                  if (isNew)
                    Row(
                      children: [
                        Expanded(child: _field(principal, _t('Loan amount', 'ঋণের পরিমাণ'), money: true)),
                        const SizedBox(width: 12),
                        Expanded(child: _field(owed, _t('Still owed today (if older)', 'আজ কত বাকি (পুরোনো হলে)'), money: true)),
                      ],
                    ),
                  if (isNew) const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(child: _field(rate, _t('Interest % a year', 'বার্ষিক সুদ %'))),
                      const SizedBox(width: 12),
                      Expanded(child: _field(emi, _t('Installment amount', 'কিস্তির পরিমাণ'), money: true)),
                      const SizedBox(width: 12),
                      Expanded(child: _field(months, _t('Installments (months)', 'কত মাস'))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('loan_next_date'),
                    icon: const Icon(Icons.event, size: 18),
                    label: Text(next.isEmpty ? _t('Next installment date', 'পরবর্তী কিস্তির তারিখ') : '${_t('Next installment', 'পরবর্তী কিস্তি')}: $next'),
                    onPressed: () => guarded('money_accounts:498', () async {
                      final d = await showDatePicker(
                        context: ctx,
                        initialDate: DateTime.tryParse(next) ?? DateTime.now().add(const Duration(days: 30)),
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2100),
                      );
                      if (d != null) set(() => next = _ymd(d));
                    }),
                  ),
                  if (isNew) ...[
                    const SizedBox(height: 12),
                    Text(_t('Where did the money go?', 'টাকা কোথায় এসেছিল?'), style: TextStyle(color: Zinc.muted, fontSize: 12)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _chip(_t('Taken earlier — already spent', 'আগেই নেওয়া — খরচ হয়ে গেছে'), into == null, () => set(() => into = null)),
                        for (final a in _accounts) _chip('${_t('Came into', 'এসেছে')} ${a.name}', into == a.account, () => set(() => into = a.account)),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  _field(notes, _t('Notes (guarantor, papers kept where…)', 'নোট')),
                  if (err != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(err!, style: TextStyle(color: _red)),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Cancel', 'বাতিল'))),
            FilledButton(
              key: const ValueKey('save_loan'),
              style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
              onPressed: () => guarded('money_accounts:537', () async {
                final body = <String, dynamic>{
                  'name': ?loan?['name'],
                  'loan_title': title.text.trim(),
                  'lender': lender.text.trim(),
                  'loan_type': type,
                  'interest_rate_pct': double.tryParse(rate.text.trim()) ?? 0,
                  'monthly_emi': parseBdAmount(emi.text),
                  'tenure_months': int.tryParse(months.text.trim()) ?? 0,
                  'next_due_date': next.isEmpty ? null : next,
                  'notes': notes.text.trim(),
                  if (isNew) 'principal_amount': parseBdAmount(principal.text),
                  if (isNew && parseBdAmount(owed.text) > 0) 'outstanding_balance': parseBdAmount(owed.text),
                  'received_into': ?into,
                };
                try {
                  await _api.saveLoan(body);
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  set(() => err = e.toString().replaceAll('Exception: ', ''));
                }
              }),
              child: Text(_t('Save', 'সংরক্ষণ')),
            ),
          ],
        ),
      ),
    );
    if (ok == true) await _load();
  }

  Future<void> _settleDue(String party, double due, {required bool customer}) async {
    final amount = TextEditingController(text: formatBdAmountText(due.toStringAsFixed(0)));
    String? acc = _accounts.isEmpty ? null : _accounts.first.account;
    String? err;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false, // not closed by a stray tap while money is being saved
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          backgroundColor: Zinc.raised,
          title: Text(customer ? '${_t('Collect from', 'টাকা নিন')} $party' : '${_t('Pay', 'টাকা দিন')} $party', style: TextStyle(color: Zinc.text)),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${customer ? _t('They owe', 'তাদের বাকি') : _t('We owe', 'আমাদের দেনা')} ${tk(due)}',
                  style: TextStyle(color: Zinc.muted, fontFeatures: Zinc.tabular),
                ),
                const SizedBox(height: 12),
                _field(amount, customer ? _t('Amount received', 'কত পেলাম') : _t('Amount paid', 'কত দিলাম'), money: true, autofocus: true),
                const SizedBox(height: 12),
                Text(customer ? _t('Received into', 'কোথায় এলো') : _t('Paid from', 'কোথা থেকে'), style: TextStyle(color: Zinc.muted, fontSize: 12)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [for (final a in _accounts) _chip('${a.name}  ${tk(a.balance)}', acc == a.account, () => set(() => acc = a.account))],
                ),
                if (err != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(err!, style: TextStyle(color: _red)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Cancel', 'বাতিল'))),
            FilledButton(
              key: const ValueKey('confirm_settle'),
              style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
              onPressed: () => guarded('money_accounts:611', () async {
                final amt = parseBdAmount(amount.text);
                if (amt <= 0 || acc == null) return set(() => err = _t('Enter the amount and pick an account.', 'টাকার পরিমাণ ও অ্যাকাউন্ট দিন।'));
                try {
                  if (customer) {
                    await _api.recordCustomerCollection(customer: party, amount: amt, receivingAccount: acc);
                  } else {
                    await _api.recordSupplierSettlement(supplier: party, amount: amt, paymentAccount: acc);
                  }
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  set(() => err = e.toString().replaceAll('Exception: ', ''));
                }
              }),
              child: Text(_t('Save', 'সংরক্ষণ')),
            ),
          ],
        ),
      ),
    );
    if (ok == true) await _load();
  }

  /// Compare the app's balance with the bank / bKash statement (or a cash count) and record the result.
  Future<void> _checkStatement(FinancialAccountItem a) async {
    final stmt = TextEditingController();
    String? result, err;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          backgroundColor: Zinc.raised,
          title: Text('${_t('Check', 'মেলান')} ${a.name}', style: TextStyle(color: Zinc.text)),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_t('The app says', 'অ্যাপ বলছে')} ${tk(a.balance)}',
                  style: TextStyle(color: Zinc.muted, fontFeatures: Zinc.tabular),
                ),
                const SizedBox(height: 12),
                _field(
                  stmt,
                  a.type == 'Cash' ? _t('Counted in the box', 'বাক্সে গুনে পেলাম') : _t('Balance on the statement / app', 'স্টেটমেন্টে ব্যালান্স'),
                  money: true,
                  autofocus: true,
                ),
                if (result != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(result!, style: TextStyle(color: Zinc.text)),
                  ),
                if (err != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(err!, style: TextStyle(color: _red)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(result == null ? _t('Cancel', 'বাতিল') : _t('Done', 'ঠিক আছে'))),
            if (result == null)
              FilledButton(
                key: const ValueKey('confirm_check'),
                style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
                onPressed: () => guarded('money_accounts:680', () async {
                  try {
                    final r = await _api.reconcileAccount(
                      account: a.account,
                      reconciliationType: a.type == 'Cash' ? 'Cash' : 'Bank',
                      statementBalance: parseBdAmount(stmt.text),
                    );
                    final diff = _num(r['difference']);
                    set(
                      () => result = diff.abs() < 1
                          ? _t('Matches. Saved.', 'মিলে গেছে। সংরক্ষিত।')
                          : '${_t('Difference', 'পার্থক্য')} ${tk(diff)} — ${_t('saved; look for a missing entry in this account\'s movements.', 'সংরক্ষিত; এই অ্যাকাউন্টের লেনদেনে বাদ পড়া এন্ট্রি খুঁজুন।')}',
                    );
                  } catch (e) {
                    set(() => err = e.toString().replaceAll('Exception: ', ''));
                  }
                }),
                child: Text(_t('Check', 'মেলান')),
              ),
          ],
        ),
      ),
    );
  }
}

/// Small (i) next to a section title: hover for the hint, tap for the full explanation.
class InfoDot extends StatelessWidget {
  final String title;
  final String text;
  const InfoDot({super.key, required this.title, required this.text});

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: text,
    visualDensity: VisualDensity.compact,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
    icon: Icon(Icons.info_outline, size: 16, color: Zinc.muted),
    onPressed: () => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Zinc.raised,
        title: Text(title, style: TextStyle(color: Zinc.text, fontSize: 16)),
        content: Text(text, style: TextStyle(color: Zinc.text, height: 1.4)),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(_t('Got it', 'বুঝেছি')))],
      ),
    ),
  );
}
