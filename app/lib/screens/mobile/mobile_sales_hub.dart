import 'package:flutter/material.dart';

import '../../services/pos_api_service.dart';
import 'mobile_sale_checks.dart';
import 'mobile_theme.dart';
import 'mobile_sales_view.dart';

/// Sales menu: every sale, and "To check" — sales the shop couldn't match to their sticker (see MobileSaleChecksView).
class MobileSalesHub extends StatefulWidget {
  final PosApiService apiService;
  final int openChecks;
  const MobileSalesHub({super.key, required this.apiService, this.openChecks = 0});

  @override
  State<MobileSalesHub> createState() => _MobileSalesHubState();
}

class _MobileSalesHubState extends State<MobileSalesHub> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      TabBar(
        controller: _tabs,
        indicatorSize: TabBarIndicatorSize.tab,
        tabs: [
          const Tab(key: ValueKey('tab_sales'), text: 'Sales'),
          Tab(
            key: const ValueKey('tab_checks'),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Text('To check'),
              if (widget.openChecks > 0) ...[
                const SizedBox(width: 6),
                Badge(backgroundColor: Zinc.accent, textColor: Zinc.onAccent, label: Text('${widget.openChecks}')),
              ],
            ]),
          ),
        ],
      ),
      Expanded(
        child: TabBarView(controller: _tabs, children: [
          MobileSalesView(apiService: widget.apiService),
          MobileSaleChecksView(apiService: widget.apiService),
        ]),
      ),
    ]);
  }
}
