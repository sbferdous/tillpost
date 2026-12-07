import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../models/cashier_model.dart';
import '../services/lan_scanner_server.dart';
import '../services/pairing.dart';
import '../services/localization_service.dart';
import '../services/pos_api_service.dart';
import '../state/cart_controller.dart';
import '../widgets/first_time_setup_wizard.dart';
import '../widgets/error_bubble.dart';

/// Dropdown id for the shop owner entry (logs in with the owner password).
const String kOwnerLoginId = '__owner__';

class LoginScreen extends StatefulWidget {
  final PosApiService apiService;
  final Function(String operatorName, String? cashierId) onLoginSuccess;

  /// Called after the API service has switched to the verified TEST sandbox.
  final VoidCallback? onEnterSandbox;
  final CartController? cartController;

  const LoginScreen({
    super.key,
    required this.apiService,
    required this.onLoginSuccess,
    this.onEnterSandbox,
    this.cartController,
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _passwordController = TextEditingController();
  final _passwordFocusNode = FocusNode();

  int? _lockoutSecondsRemaining;
  Timer? _lockoutTimer;

  bool _isLoading = true;
  bool _isSubmitting = false;
  bool _obscurePassword = true;
  bool _isInitialized = false;
  bool _setupWizardShown = false; // fresh shop: open the First-Run Wizard once, automatically
  bool _isBackendOffline = false;
  bool _isEnteringSandbox = false;
  String? _errorMessage;

  List<Map<String, dynamic>> _cashiers = [];
  String _ownerUsername = '';
  String _ownerName = '';
  String? _selectedCashierId;
  String _selectedCashierName = 'Operator';

  /// Display name via [CashierModel] (employee_name, falling back to name).
  String _cashierName(Map<String, dynamic> c) => CashierModel.fromJson(c).name;

  bool get _isConfigured =>
      widget.apiService.config.isConfigured && widget.apiService.baseUrl.isNotEmpty;

  void _startLockoutCountdown(int seconds) {
    _lockoutTimer?.cancel();
    setState(() {
      _lockoutSecondsRemaining = seconds;
    });
    _lockoutTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        if ((_lockoutSecondsRemaining ?? 0) <= 1) {
          _lockoutSecondsRemaining = null;
          timer.cancel();
        } else {
          _lockoutSecondsRemaining = _lockoutSecondsRemaining! - 1;
        }
      });
    });
  }

  @override
  void initState() {
    super.initState();
    LanScannerServer.instance.start();
    _loadSecurityStatus();
  }

  @override
  void dispose() {
    _lockoutTimer?.cancel();
    _passwordController.dispose();
    _passwordFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadSecurityStatus() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _isBackendOffline = false;
    });

    // Fail closed: never issue requests without a configured, absolute backend URL.
    if (!_isConfigured) {
      setState(() => _isLoading = false);
      return;
    }

    try {
      // Find a working route first (shop name, else its Tailscale IP): the health monitor only starts after
      // sign-in, and a laptop whose network can't resolve the shop's name would stop here.
      await widget.apiService.checkConnection();
      final status = await widget.apiService.getSecurityStatus();
      final cashiersList = (status['cashiers'] as List<dynamic>?)
              ?.map((c) => c as Map<String, dynamic>)
              .toList() ??
          [];

      if (mounted) {
        setState(() {
          _isInitialized = status['initialized'] == true;
          _cashiers = cashiersList;
          _ownerUsername = status['owner_username']?.toString() ?? '';
          _ownerName = status['owner_name']?.toString() ?? '';
          if (_cashiers.isNotEmpty) {
            _selectedCashierId = _cashiers.first['id']?.toString();
            _selectedCashierName = _cashierName(_cashiers.first);
          } else if (_ownerUsername.isNotEmpty) {
            _selectedCashierId = kOwnerLoginId;
            _selectedCashierName = _ownerName.isNotEmpty ? _ownerName : _ownerUsername;
          }
          _isLoading = false;
        });
        _passwordFocusNode.requestFocus();
        if (status['requires_first_time_setup'] == true && !_setupWizardShown) {
          _setupWizardShown = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _showFirstTimeSetupDialog();
          });
        }
      }
    } catch (e) {
      if (mounted) {
        final errStr = e.toString();
        final isConn = errStr.contains('Connection refused') ||
            errStr.contains('SocketException') ||
            errStr.contains('ClientException') ||
            errStr.contains('Network is unreachable');
        setState(() {
          _isLoading = false;
          _isBackendOffline = isConn;
          _errorMessage = isConn ? null : 'Failed to connect to backend: $e';
        });
      }
    }
  }

  Future<void> _handleLogin() async {
    if (_isSubmitting || !_isConfigured || !_isInitialized) return;
    if (_selectedCashierId == kOwnerLoginId) {
      await _handleOwnerLogin();
    } else {
      await _handleCashierPinLogin();
    }
  }

  Future<void> _handleCashierPinLogin() async {
    final password = _passwordController.text.trim();
    if (password.isEmpty) {
      setState(() => _errorMessage = 'Please enter your password or PIN.');
      return;
    }

    if (_lockoutSecondsRemaining != null && _lockoutSecondsRemaining! > 0) {
      setState(() => _errorMessage = 'Terminal locked. Please wait $_lockoutSecondsRemaining seconds.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      Map<String, dynamic> res;
      try {
        if (_selectedCashierId != null && _selectedCashierId!.isNotEmpty) {
          res = await widget.apiService.loginCashierPin(
            cashierId: _selectedCashierId!,
            pin: password,
          );
        } else {
          res = await widget.apiService.verifyNormalAccess(
            password: password,
            cashierId: _selectedCashierId,
          );
        }
      } catch (e) {
        // Fallback for mock environments that exclusively mock verifyNormalAccess
        // (404 plain-text response throws FormatException, or PosApiException on 404)
        final errStr = e.toString().toLowerCase();
        if (e is FormatException ||
            errStr.contains('not found') ||
            errStr.contains('404') ||
            errStr.contains('unknown method')) {
          res = await widget.apiService.verifyNormalAccess(
            password: password,
            cashierId: _selectedCashierId,
          );
        } else {
          rethrow;
        }
      }

      if (mounted) {
        setState(() => _isSubmitting = false);
        final op = res['operator']?.toString() ?? _selectedCashierName;
        final cId = res['cashier_id']?.toString() ?? _selectedCashierId;
        widget.onLoginSuccess(op, cId);
      }
    } catch (e) {
      if (mounted) {
        final errMsg = e is PosApiException ? e.message : 'Authentication failed: $e';
        if (errMsg.contains('seconds') || errMsg.contains('locked') || errMsg.contains('Lockout')) {
          final match = RegExp(r'(\d+)\s+seconds').firstMatch(errMsg);
          if (match != null) {
            final secs = int.tryParse(match.group(1) ?? '60') ?? 60;
            _startLockoutCountdown(secs);
          }
        }
        setState(() {
          _isSubmitting = false;
          _errorMessage = errMsg;
        });
        _passwordFocusNode.requestFocus();
      }
    }
  }

  Future<void> _handleOwnerLogin() async {
    final password = _passwordController.text.trim();
    if (password.isEmpty) {
      setState(() => _errorMessage = 'Please enter your password.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final res = await widget.apiService.loginOwnerOrAdmin(
        username: _ownerUsername,
        password: password,
      );
      if (mounted) {
        setState(() => _isSubmitting = false);
        widget.onLoginSuccess(res['operator']?.toString() ?? _selectedCashierName, null);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = e is PosApiException ? e.message : 'Authentication failed: $e';
        });
        _passwordFocusNode.requestFocus();
      }
    }
  }

  /// Developer Mode: confirm, protect any unsaved cart, then switch to the verified TEST sandbox.
  Future<void> _enterSandbox() async {
    if (_isEnteringSandbox) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F23),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFF27272A)),
        ),
        title: Text(ctx.loc.enterSandboxTitle, style: const TextStyle(color: Colors.white, fontSize: 16)),
        content: Text(ctx.loc.enterSandboxBody, style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(ctx.loc.cancel, style: const TextStyle(color: Color(0xFFA1A1AA))),
          ),
          FilledButton(
            key: const ValueKey('btn_confirm_sandbox'),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(ctx.loc.enterSandboxBtn),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    // Unsaved cart protection: never silently discard an active cart.
    final cart = widget.cartController;
    if (cart != null && (cart.isNotEmpty || cart.hasHeldTabs)) {
      final shouldDiscard = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1F1F23),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Color(0xFFEAB308), width: 1.5),
          ),
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Color(0xFFEAB308), size: 24),
              SizedBox(width: 8),
              Text('Unsaved Cart in Progress', style: TextStyle(color: Colors.white, fontSize: 16)),
            ],
          ),
          content: Text(
            'You have an active cart with ${cart.itemCount} items '
            '(${cart.totalUnits} units, ৳ ${cart.totalPayable.toStringAsFixed(2)}).\n\n'
            'Switching environments will discard this active cart. Do you want to proceed?',
            style: const TextStyle(color: Color(0xFFD1D5DB), fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Keep Cart & Cancel', style: TextStyle(color: Color(0xFF9CA3AF))),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFE11D48),
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Discard Cart & Switch'),
            ),
          ],
        ),
      );
      if (shouldDiscard != true) return;
      cart.discardAllTabs();
    }

    setState(() {
      _isEnteringSandbox = true;
      _errorMessage = null;
    });
    // A failed handshake invalidates the service config; keep the shop's own server to fall back to.
    final previous = widget.apiService.config;
    try {
      // Verifies the server identifies as TEST before anything is used (fails closed).
      await widget.apiService.switchEnvironment(TillpostEnvironment.test);
      if (mounted) widget.onEnterSandbox?.call();
    } catch (e) {
      widget.apiService.resetEnvironment(previous);
      if (mounted) {
        await _loadSecurityStatus(); // clears _errorMessage, so set the explanation after it
        if (mounted) {
          setState(() => _errorMessage =
              'No test sandbox on this PC (${TillpostEnvironmentConfig.defaultTestUrl}). Developer Mode only works on the development machine.');
        }
      }
    } finally {
      if (mounted) setState(() => _isEnteringSandbox = false);
    }
  }

  Future<void> _showFirstTimeSetupDialog() async {
    if (!_isConfigured) {
      setState(() => _errorMessage = context.loc.serverNotConfigured);
      return;
    }

    final completed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          backgroundColor: const Color(0xFF09090B),
          appBar: AppBar(
            backgroundColor: const Color(0xFF1F1F23),
            elevation: 0,
            title: const Text('First-Time Setup Wizard', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
            leading: IconButton(
              icon: const Icon(Icons.close, color: Colors.white),
              onPressed: () => Navigator.of(ctx).pop(false),
            ),
          ),
          body: FirstTimeSetupWizard(
            apiService: widget.apiService,
            onSetupCompleted: () {
              Navigator.of(ctx).pop(true);
            },
          ),
        ),
      ),
    );

    if (completed == true && mounted) {
      _loadSecurityStatus();
    }
  }

  Future<void> _showRecoveryDialog() async {
    int selectedTab = 0; // 0 = Reset Operator PIN, 1 = Emergency Recovery Code, 2 = Reset Master Control (Frappe Admin)
    final masterCtrl = TextEditingController();
    final newNormalCtrl = TextEditingController();
    final confirmNormalCtrl = TextEditingController();

    final recoveryCodeCtrl = TextEditingController();
    final newMasterFromCodeCtrl = TextEditingController();
    final confirmMasterFromCodeCtrl = TextEditingController();

    final adminCtrl = TextEditingController();
    final newMasterCtrl = TextEditingController();
    final confirmMasterCtrl = TextEditingController();
    final optNormalCtrl = TextEditingController();

    String? dialogError;
    bool dialogSubmitting = false;

    await showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (_, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: Color(0xFFEAB308), width: 1.5),
              ),
              title: Row(
                children: [
                  const Icon(Icons.lock_reset, color: Color(0xFFEAB308), size: 26),
                  const SizedBox(width: 10),
                  Text(
                    context.loc.credentialRecoveryTitle,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 17),
                  ),
                ],
              ),
              content: SizedBox(
                width: 500,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.loc.recoveryFlowDescription,
                      style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, height: 1.4),
                    ),
                    const SizedBox(height: 16),
                    // 3-Way Mode Selector
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF141417),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF27272A)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              onTap: () => setDialogState(() {
                                selectedTab = 0;
                                dialogError = null;
                              }),
                              borderRadius: const BorderRadius.horizontal(left: Radius.circular(8)),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: selectedTab == 0 ? const Color(0xFFEAB308) : Colors.transparent,
                                  borderRadius: const BorderRadius.horizontal(left: Radius.circular(8)),
                                ),
                                child: Text(
                                  'Cashier PIN',
                                  style: TextStyle(
                                    color: selectedTab == 0 ? Colors.black : const Color(0xFFA1A1AA),
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: InkWell(
                              onTap: () => setDialogState(() {
                                selectedTab = 1;
                                dialogError = null;
                              }),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: selectedTab == 1 ? const Color(0xFFEAB308) : Colors.transparent,
                                ),
                                child: Text(
                                  'Emergency Code',
                                  style: TextStyle(
                                    color: selectedTab == 1 ? Colors.black : const Color(0xFFA1A1AA),
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: InkWell(
                              onTap: () => setDialogState(() {
                                selectedTab = 2;
                                dialogError = null;
                              }),
                              borderRadius: const BorderRadius.horizontal(right: Radius.circular(8)),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: selectedTab == 2 ? const Color(0xFFEAB308) : Colors.transparent,
                                  borderRadius: const BorderRadius.horizontal(right: Radius.circular(8)),
                                ),
                                child: Text(
                                  'Frappe Admin',
                                  style: TextStyle(
                                    color: selectedTab == 2 ? Colors.black : const Color(0xFFA1A1AA),
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (dialogError != null) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF450A0A),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFE11D48)),
                        ),
                        child: Text(dialogError!, style: const TextStyle(color: Colors.white, fontSize: 12)),
                      ),
                      const SizedBox(height: 14),
                    ],
                    if (selectedTab == 0) ...[
                      Text(
                        context.loc.authWithMasterToResetPin,
                        style: const TextStyle(color: Color(0xFFD1D5DB), fontSize: 12),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: masterCtrl,
                        obscureText: true,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: context.loc.masterControlPasswordLabel,
                          prefixIcon: Icon(Icons.admin_panel_settings, color: Color(0xFFEAB308)),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: newNormalCtrl,
                        obscureText: true,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: context.loc.newOperatorPinHint,
                          prefixIcon: Icon(Icons.lock_outline, color: Color(0xFFA1A1AA)),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: confirmNormalCtrl,
                        obscureText: true,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: context.loc.confirmNewOperatorPinHint,
                          prefixIcon: Icon(Icons.check_circle_outline, color: Color(0xFFA1A1AA)),
                        ),
                      ),
                    ] else if (selectedTab == 1) ...[
                      const Text(
                        'Redeem one of your 10 one-time emergency recovery codes to reset Master Control password without Frappe Admin.',
                        style: TextStyle(color: Color(0xFFD1D5DB), fontSize: 12, height: 1.4),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: recoveryCodeCtrl,
                        style: const TextStyle(color: Colors.white, fontFamily: 'monospace', letterSpacing: 1.2),
                        decoration: const InputDecoration(
                          labelText: 'One-Time Recovery Code (REC-XXXX-XXXX)',
                          prefixIcon: Icon(Icons.vpn_key, color: Color(0xFFEAB308)),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: newMasterFromCodeCtrl,
                        obscureText: true,
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: 'New Master Control Password (min 8 chars)',
                          prefixIcon: Icon(Icons.shield, color: Color(0xFFEAB308)),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: confirmMasterFromCodeCtrl,
                        obscureText: true,
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: 'Confirm New Master Control Password',
                          prefixIcon: Icon(Icons.check_circle_outline, color: Color(0xFFA1A1AA)),
                        ),
                      ),
                    ] else ...[
                      Text(
                        context.loc.authWithFrappeToResetMaster,
                        style: const TextStyle(color: Color(0xFFD1D5DB), fontSize: 12),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: adminCtrl,
                        obscureText: true,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: context.loc.frappeAdminPasswordLabel,
                          prefixIcon: Icon(Icons.security, color: Color(0xFFE11D48)),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: newMasterCtrl,
                        obscureText: true,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: context.loc.newMasterPasswordHint,
                          prefixIcon: Icon(Icons.admin_panel_settings, color: Color(0xFFEAB308)),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: confirmMasterCtrl,
                        obscureText: true,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: context.loc.confirmNewMasterPasswordHint,
                          prefixIcon: Icon(Icons.check_circle_outline, color: Color(0xFFA1A1AA)),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: optNormalCtrl,
                        obscureText: true,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: context.loc.newOperatorPinOptionalHint,
                          prefixIcon: Icon(Icons.person_outline, color: Color(0xFFA1A1AA)),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: dialogSubmitting ? null : () => Navigator.pop(ctx),
                  child: Text(context.loc.cancel, style: const TextStyle(color: Color(0xFFA1A1AA))),
                ),
                ElevatedButton(
                  onPressed: dialogSubmitting
                      ? null
                      : () async {
                          if (selectedTab == 0) {
                            final m = masterCtrl.text.trim();
                            final n1 = newNormalCtrl.text.trim();
                            final n2 = confirmNormalCtrl.text.trim();
                            if (m.isEmpty) {
                              setDialogState(() => dialogError = 'Master Control Password is required.');
                              return;
                            }
                            if (n1.length < 4) {
                              setDialogState(() => dialogError = 'New Operator PIN must be at least 4 characters.');
                              return;
                            }
                            if (n1 != n2) {
                              setDialogState(() => dialogError = 'New Operator PINs do not match.');
                              return;
                            }
                            setDialogState(() {
                              dialogSubmitting = true;
                              dialogError = null;
                            });
                            try {
                              await widget.apiService.recoverCredentials(
                                recoveryType: 'normal',
                                masterPassword: m,
                                newNormalPassword: n1,
                              );
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    backgroundColor: const Color(0xFF064E3B),
                                    content: Text(context.loc.operatorPinResetSuccess),
                                  ),
                                );
                                _passwordController.clear();
                                _passwordFocusNode.requestFocus();
                              }
                            } catch (e) {
                              setDialogState(() {
                                dialogSubmitting = false;
                                dialogError = e is PosApiException ? e.message : 'Recovery failed: $e';
                              });
                            }
                          } else if (selectedTab == 1) {
                            final code = recoveryCodeCtrl.text.trim().toUpperCase();
                            final m1 = newMasterFromCodeCtrl.text.trim();
                            final m2 = confirmMasterFromCodeCtrl.text.trim();
                            if (code.isEmpty) {
                              setDialogState(() => dialogError = 'Emergency recovery code is required.');
                              return;
                            }
                            if (m1.length < 8) {
                              setDialogState(() => dialogError = 'New Master Password must be at least 8 characters.');
                              return;
                            }
                            if (m1 != m2) {
                              setDialogState(() => dialogError = 'New Master Passwords do not match.');
                              return;
                            }
                            setDialogState(() {
                              dialogSubmitting = true;
                              dialogError = null;
                            });
                            try {
                              await widget.apiService.recoverWithCode(
                                recoveryCode: code,
                                newMasterPassword: m1,
                              );
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    backgroundColor: Color(0xFF064E3B),
                                    content: Text('Master Control password successfully reset using emergency code.'),
                                  ),
                                );
                                _loadSecurityStatus();
                              }
                            } catch (e) {
                              setDialogState(() {
                                dialogSubmitting = false;
                                dialogError = e is PosApiException ? e.message : 'Recovery failed: $e';
                              });
                            }
                          } else {
                            final a = adminCtrl.text.trim();
                            final m1 = newMasterCtrl.text.trim();
                            final m2 = confirmMasterCtrl.text.trim();
                            final n = optNormalCtrl.text.trim();
                            if (a.isEmpty) {
                              setDialogState(() => dialogError = 'Frappe Administrator Password is required.');
                              return;
                            }
                            if (m1.length < 6) {
                              setDialogState(() => dialogError = 'New Master Password must be at least 6 characters.');
                              return;
                            }
                            if (m1 != m2) {
                              setDialogState(() => dialogError = 'New Master Passwords do not match.');
                              return;
                            }
                            if (n.isNotEmpty && n.length < 4) {
                              setDialogState(() => dialogError = 'Operator PIN must be at least 4 characters.');
                              return;
                            }
                            setDialogState(() {
                              dialogSubmitting = true;
                              dialogError = null;
                            });
                            try {
                              await widget.apiService.recoverCredentials(
                                recoveryType: 'master',
                                adminPassword: a,
                                newMasterPassword: m1,
                                newNormalPassword: n.isNotEmpty ? n : null,
                              );
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    backgroundColor: const Color(0xFF064E3B),
                                    content: Text(context.loc.masterControlResetSuccess),
                                  ),
                                );
                                _loadSecurityStatus();
                              }
                            } catch (e) {
                              setDialogState(() {
                                dialogSubmitting = false;
                                dialogError = e is PosApiException ? e.message : 'Recovery failed: $e';
                              });
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFEAB308),
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  ),
                  child: dialogSubmitting
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                      : Text(
                          selectedTab == 0
                              ? context.loc.resetOperatorPin
                              : (selectedTab == 1 ? 'REDEEM & RESET' : context.loc.resetMasterControl),
                          style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // LAYOUT
  // ---------------------------------------------------------------------------

  static const _canvas = Color(0xFF09090B);
  static const _surface = Color(0xFF141417);
  static const _surfaceElevated = Color(0xFF1F1F23);
  static const _border = Color(0xFF27272A);
  static const _brand = Color(0xFFE11D48);
  static const _brandDark = Color(0xFF8B0C13);
  static const _textSecondary = Color(0xFFA1A1AA);
  static const _textMuted = Color(0xFF71717A);

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): _handleLogin,
        const SingleActivator(LogicalKeyboardKey.numpadEnter): _handleLogin,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: _canvas,
          body: Stack(
            children: [
              Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 72),
                  child: _buildSplitCard(),
                ),
              ),
              Positioned(top: 24, right: 24, child: _buildLanguageToggle()),
              Positioned(top: 80, right: 24, child: _buildPairedDeviceBubbles()),
              Positioned(left: 24, bottom: 24, child: _buildDeveloperModeButton()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSplitCard() {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 880, minWidth: 720, minHeight: 520),
      child: Container(
        decoration: BoxDecoration(
          color: _surface,
          border: Border.all(color: _border),
          borderRadius: BorderRadius.circular(16),
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                flex: 480,
                child: Padding(
                  padding: const EdgeInsets.all(48),
                  child: _isLoading
                      ? Center(child: Text(context.loc.loading, style: const TextStyle(color: _textSecondary)))
                      : _buildSignInPanel(),
                ),
              ),
              const VerticalDivider(width: 1, thickness: 1, color: _border),
              Flexible(
                flex: 400,
                child: Padding(
                  padding: const EdgeInsets.all(40),
                  child: _buildPairingPanel(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBrandHeader() {
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.asset(
            'assets/logo/tillpost-logo.png',
            width: 36,
            height: 36,
            errorBuilder: (_, _, _) => const Icon(Icons.storefront, color: _brand, size: 32),
          ),
        ),
        const SizedBox(width: 12),
        const Flexible(
          child: Text(
            'Tillpost',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600, color: Colors.white),
          ),
        ),
      ],
    );
  }

  Widget _buildSignInPanel() {
    final children = <Widget>[_buildBrandHeader(), const SizedBox(height: 32)];

    if (!_isConfigured) {
      children.add(_buildNotice(Icons.cloud_off, context.loc.serverNotConfigured));
    } else if (_isBackendOffline) {
      children.addAll([
        _buildNotice(Icons.wifi_off, context.loc.serverUnreachable),
        const SizedBox(height: 16),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            side: const BorderSide(color: _border),
            minimumSize: const Size.fromHeight(48),
          ),
          onPressed: _loadSecurityStatus,
          child: Text(context.loc.retry),
        ),
      ]);
    } else if (!_isInitialized) {
      children.addAll([
        _buildNotice(Icons.security, '${context.loc.securitySetupRequired}\n${context.loc.securitySetupDesc}'),
        const SizedBox(height: 16),
        _buildPrimaryButton(label: context.loc.setupCredentialsNow, onPressed: _showFirstTimeSetupDialog),
      ]);
    } else {
      children.addAll(_buildSignInForm());
    }

    if (_errorMessage != null) {
      children.addAll([const SizedBox(height: 16), _buildErrorBar(_errorMessage!)]);
    }

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  List<Widget> _buildSignInForm() {
    final options = <DropdownMenuItem<String>>[
      for (final c in _cashiers)
        DropdownMenuItem(
          value: c['id']?.toString() ?? '',
          child: Text(_cashierName(c),
              overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14)),
        ),
      if (_ownerUsername.isNotEmpty)
        DropdownMenuItem(
          value: kOwnerLoginId,
          child: Text('${_ownerName.isNotEmpty ? _ownerName : _ownerUsername} (Owner)',
              overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14)),
        ),
    ];
    final isLocked = _lockoutSecondsRemaining != null && _lockoutSecondsRemaining! > 0;

    return [
      if (options.isNotEmpty) ...[
        Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: _surfaceElevated,
            border: Border.all(color: _border),
            borderRadius: BorderRadius.circular(8),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              key: const ValueKey('cashier_dropdown'),
              value: _selectedCashierId,
              isExpanded: true,
              dropdownColor: _surfaceElevated,
              iconEnabledColor: _textSecondary,
              hint: Text(context.loc.selectCashier, style: const TextStyle(color: _textSecondary)),
              items: options,
              onChanged: (val) {
                if (val == null) return;
                setState(() {
                  _selectedCashierId = val;
                  _selectedCashierName = val == kOwnerLoginId
                      ? (_ownerName.isNotEmpty ? _ownerName : _ownerUsername)
                      : _cashierName(_cashiers.firstWhere((c) => c['id']?.toString() == val));
                  _errorMessage = null;
                });
                _passwordFocusNode.requestFocus();
              },
            ),
          ),
        ),
        const SizedBox(height: 16),
      ],
      SizedBox(
        height: 48,
        child: TextField(
          controller: _passwordController,
          focusNode: _passwordFocusNode,
          autofocus: true,
          obscureText: _obscurePassword,
          style: const TextStyle(color: Colors.white, fontSize: 15),
          onSubmitted: (_) => _handleLogin(),
          decoration: InputDecoration(
            hintText: context.loc.operatorPasswordPin,
            hintStyle: const TextStyle(color: _textMuted),
            filled: true,
            fillColor: _surfaceElevated,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: _border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: _brand, width: 1.5),
            ),
            suffixIcon: IconButton(
              icon: Icon(
                _obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                color: _textSecondary,
                size: 20,
              ),
              onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
            ),
          ),
        ),
      ),
      if (isLocked) ...[
        const SizedBox(height: 12),
        _buildErrorBar('Terminal locked. Please wait $_lockoutSecondsRemaining seconds.'),
      ],
      const SizedBox(height: 24),
      _buildPrimaryButton(
        label: context.loc.signIn,
        onPressed: (_isSubmitting || isLocked) ? null : _handleLogin,
        isBusy: _isSubmitting,
      ),
      const SizedBox(height: 10),
      Text(
        context.loc.enterToSignIn,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 12, color: _textMuted),
      ),
      const SizedBox(height: 8),
      TextButton(
        onPressed: _isSubmitting ? null : _showRecoveryDialog,
        child: Text(context.loc.forgotPassword, style: const TextStyle(color: _textSecondary, fontSize: 12)),
      ),
    ];
  }

  Widget _buildPrimaryButton({required String label, VoidCallback? onPressed, bool isBusy = false}) {
    return SizedBox(
      height: 52,
      child: FilledButton(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) return _border;
            if (states.contains(WidgetState.pressed) || states.contains(WidgetState.hovered)) return _brandDark;
            return _brand;
          }),
          foregroundColor: const WidgetStatePropertyAll(Colors.white),
          shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
        ),
        onPressed: onPressed,
        child: isBusy
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      ),
    );
  }

  /// Login errors: white text for contrast, brand red only on icon and left bar.
  Widget _buildErrorBar(String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: const BoxDecoration(
        color: _surfaceElevated,
        border: Border(left: BorderSide(color: _brand, width: 2)),
      ),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded, color: _brand, size: 16),
          const SizedBox(width: 8),
          Expanded(child: Text(message, style: const TextStyle(color: Colors.white, fontSize: 13))),
        ],
      ),
    );
  }

  Widget _buildNotice(IconData icon, String message) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _surfaceElevated,
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: _textSecondary, size: 18),
          const SizedBox(width: 10),
          Expanded(child: Text(message, style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.4))),
        ],
      ),
    );
  }

  Widget _buildPairingPanel() {
    final server = LanScannerServer.instance;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Text(
          'Pair a phone / ফোন যুক্ত করুন',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: Colors.white),
        ),
        const SizedBox(height: 24),
        Container(
          key: const ValueKey('pairing_qr_tile'),
          width: 232,
          height: 232,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
          child: ValueListenableBuilder<String?>(
            valueListenable: server.serverAddress,
            builder: (context, address, _) {
              final host = address == null ? null : Uri.tryParse(address)?.host;
              if (host == null || host.isEmpty) {
                return const Center(child: Icon(Icons.qr_code_2, size: 64, color: Color(0xFFD4D4D8)));
              }
              return QrImageView(
                data: jsonEncode(PairingInfo.fromDesktop(widget.apiService,
                        lanHost: host, lanPort: server.port, token: server.deviceToken)
                    .toJson()),
                backgroundColor: Colors.white,
                padding: EdgeInsets.zero,
                eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
                dataModuleStyle: const QrDataModuleStyle(
                  dataModuleShape: QrDataModuleShape.square,
                  color: Colors.black,
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 16),
        Text(
          context.loc.scanToPairCaption,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 14, color: _textSecondary),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: const BoxDecoration(color: _textMuted, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Text(context.loc.waitingForPhone, style: const TextStyle(fontSize: 13, color: _textSecondary)),
          ],
        ),
      ],
    );
  }

  Widget _buildPairedDeviceBubbles() {
    return ValueListenableBuilder<List<String>>(
      valueListenable: LanScannerServer.instance.pairedDevices,
      builder: (context, devices, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final name in devices)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Container(
                key: ValueKey('paired_device_$name'),
                height: 44,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: _surfaceElevated,
                  border: Border.all(color: _border),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(width: 3, color: _brand),
                    const SizedBox(width: 14),
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(color: Color(0xFF3FB950), shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 10),
                    Text(context.loc.devicePaired(name), style: const TextStyle(fontSize: 14, color: Colors.white)),
                    IconButton(
                      tooltip: context.loc.unpairDevice,
                      icon: const Icon(Icons.close, size: 16, color: _textSecondary),
                      onPressed: () => LanScannerServer.instance.unpairDevice(name),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildLanguageToggle() {
    final isBangla = LocalizationService().isBangla;
    Widget segment(String label, bool active, AppLanguage lang, String key) {
      return InkWell(
        key: ValueKey(key),
        onTap: () => setState(() => LocalizationService().setLanguage(lang)),
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          color: active ? _border : _surface,
          child: Text(label,
              style: TextStyle(fontSize: 13, color: active ? Colors.white : _textSecondary, fontWeight: FontWeight.w600)),
        ),
      );
    }

    return Container(
      height: 32,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _surface,
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          segment('EN', !isBangla, AppLanguage.english, 'lang_toggle_en'),
          Container(width: 1, color: _border),
          segment('বাং', isBangla, AppLanguage.bangla, 'lang_toggle_bn'),
        ],
      ),
    );
  }

  Widget _buildDeveloperModeButton() {
    return TextButton(
      key: const ValueKey('btn_developer_mode'),
      onPressed: _isEnteringSandbox ? null : _enterSandbox,
      child: Text('🛠 ${context.loc.developerMode}', style: const TextStyle(fontSize: 12, color: _textMuted)),
    );
  }
}

// =========================================================================
// REUSABLE MASTER CONTROL DIALOG
// =========================================================================
class MasterControlDialog {
  static Future<bool> ensureMasterControl(
    BuildContext context,
    PosApiService apiService,
  ) async {
    // If elevated session is already active within 15 minutes, proceed immediately
    if (apiService.isMasterUnlocked) {
      return true;
    }

    final passwordCtrl = TextEditingController();
    String? dialogError;
    bool isSubmitting = false;

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: Color(0xFFEAB308), width: 1.5),
              ),
              title: Row(
                children: [
                  const Icon(Icons.shield, color: Color(0xFFEAB308), size: 28),
                  const SizedBox(width: 12),
                  Text(
                    context.loc.masterControlElevationTitle,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 17),
                  ),
                ],
              ),
              content: SizedBox(
                width: 440,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.loc.masterControlElevationDesc,
                      style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 13, height: 1.4),
                    ),
                    const SizedBox(height: 18),
                    if (dialogError != null) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF450A0A),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFE11D48)),
                        ),
                        child: Text(dialogError!, style: const TextStyle(color: Colors.white, fontSize: 12)),
                      ),
                      const SizedBox(height: 14),
                    ],
                    TextField(
                      controller: passwordCtrl,
                      obscureText: true,
                      autofocus: true,
                      style: const TextStyle(color: Colors.white),
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) async {
                        final pwd = passwordCtrl.text.trim();
                        if (pwd.isEmpty) {
                          setDialogState(() => dialogError = 'Master Password is required.');
                          return;
                        }
                        setDialogState(() {
                          isSubmitting = true;
                          dialogError = null;
                        });
                        try {
                          await apiService.verifyMasterControl(masterPassword: pwd);
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } catch (e) {
                          setDialogState(() {
                            isSubmitting = false;
                            dialogError = e is PosApiException ? e.message : 'Invalid Master Password: $e';
                          });
                        }
                      },
                      decoration: InputDecoration(
                        labelText: context.loc.enterMasterPasswordHint,
                        labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                        prefixIcon: Icon(Icons.lock_outline, color: Color(0xFFEAB308)),
                        filled: true,
                        fillColor: Color(0xFF141417),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting ? null : () => Navigator.pop(ctx, false),
                  child: Text(context.loc.cancel.toUpperCase(), style: const TextStyle(color: Color(0xFFA1A1AA))),
                ),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final pwd = passwordCtrl.text.trim();
                          if (pwd.isEmpty) {
                            setDialogState(() => dialogError = 'Master Password is required.');
                            return;
                          }
                          setDialogState(() {
                            isSubmitting = true;
                            dialogError = null;
                          });
                          try {
                            await apiService.verifyMasterControl(masterPassword: pwd);
                            if (ctx.mounted) Navigator.pop(ctx, true);
                          } catch (e) {
                            setDialogState(() {
                              isSubmitting = false;
                              dialogError = e is PosApiException ? e.message : 'Invalid Master Password: $e';
                            });
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFEAB308),
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  ),
                  child: isSubmitting
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                      : Text(context.loc.unlockMasterControlBtn, style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
                ),
              ],
            );
          },
        );
      },
    );

    return result == true;
  }
}

// =========================================================================
// PRE-DELETE DEPENDENCY AUDIT DIALOG
// =========================================================================
class DependencyAuditDialog {
  static Future<bool> show(
    BuildContext context, {
    required PosApiService apiService,
    required List<String> itemCodes,
  }) async {
    // 1. Run server-side pre-delete dependency audit
    Map<String, dynamic> auditRes;
    try {
      auditRes = await apiService.auditProductsForDeletion(itemCodes);
    } catch (e) {
      if (context.mounted) {
        showErrorBubble(context, 'Pre-delete audit error: $e');
      }
      return false;
    }

    final totalCount = (auditRes['total_count'] as num?)?.toInt() ?? itemCodes.length;
    final canDeleteCount = (auditRes['can_delete_count'] as num?)?.toInt() ?? 0;
    final demoCount = (auditRes['demo_count'] as num?)?.toInt() ?? 0;
    final blockedCount = (auditRes['blocked_count'] as num?)?.toInt() ?? 0;
    final blockedList = (auditRes['blocked'] as List<dynamic>?)
            ?.map((b) => b as Map<String, dynamic>)
            .toList() ??
        [];

    if (!context.mounted) return false;

    // 2. Render breakdown modal
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1F1F23),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: demoCount > 0 ? const Color(0xFFE11D48) : (blockedCount > 0 ? const Color(0xFFEAB308) : const Color(0xFF10B981)),
              width: 1.5,
            ),
          ),
          title: Row(
            children: [
              Icon(
                demoCount > 0 ? Icons.delete_forever : (blockedCount > 0 ? Icons.warning_amber_rounded : Icons.check_circle_outline),
                color: demoCount > 0 ? const Color(0xFFE11D48) : (blockedCount > 0 ? const Color(0xFFEAB308) : const Color(0xFF10B981)),
                size: 26,
              ),
              const SizedBox(width: 12),
              Text(
                context.loc.preDeleteDependencyAuditTitle,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 17),
              ),
            ],
          ),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Metrics summary badges
                Row(
                  children: [
                    _buildBadge(context.loc.badgeTotalSelected, '$totalCount', Colors.blueGrey),
                    const SizedBox(width: 8),
                    if (demoCount > 0) ...[
                      _buildBadge(context.loc.badgeDemoPurge, '$demoCount', const Color(0xFFEAB308)),
                      const SizedBox(width: 8),
                    ],
                    _buildBadge(context.loc.badgeSafeToPurge, '$canDeleteCount', const Color(0xFF10B981)),
                    const SizedBox(width: 8),
                    _buildBadge(context.loc.badgeBlockedByHistory, '$blockedCount', blockedCount > 0 ? const Color(0xFFF43F5E) : Colors.grey),
                  ],
                ),
                const SizedBox(height: 16),

                if (demoCount > 0) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF3B0707),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFE11D48)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.flash_on, color: Color(0xFFE11D48), size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Verified Demo/Test Data ($demoCount items): Master Control will permanently remove these demo records and all their linked demo transactions, invoices, and stock history.',
                            style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12, height: 1.4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                if (blockedCount > 0) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF2A1B0A),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFEAB308)),
                    ),
                    child: Text(
                      context.loc.realBusinessRecordsSafeNotice,
                      style: const TextStyle(color: Color(0xFFF3F4F6), fontSize: 12, height: 1.4),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(context.loc.blockedProductsDetail, style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 180),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: blockedList.length,
                      separatorBuilder: (_, _) => const Divider(color: Color(0xFF27272A), height: 1),
                      itemBuilder: (context, index) {
                        final b = blockedList[index];
                        final code = b['item_code']?.toString() ?? '';
                        final name = b['item_name']?.toString() ?? code;
                        final reasons = (b['reasons'] as List<dynamic>?)?.map((r) => r.toString()).toList() ?? [];

                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                flex: 2,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(name, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                                    Text(code, style: const TextStyle(color: Color(0xFF9CA3AF), fontSize: 11)),
                                  ],
                                ),
                              ),
                              Expanded(
                                flex: 3,
                                child: Wrap(
                                  spacing: 4,
                                  runSpacing: 4,
                                  children: reasons.map((r) {
                                    return Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF450A0A),
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(color: const Color(0xFFDC2626)),
                                      ),
                                      child: Text(r, style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 10)),
                                    );
                                  }).toList(),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ] else if (demoCount == 0) ...[
                  Text(
                    context.loc.allZeroDepsNotice,
                    style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 13),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(context.loc.cancel.toUpperCase(), style: const TextStyle(color: Color(0xFFA1A1AA))),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFE11D48),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              ),
              child: Text(
                blockedCount > 0
                    ? context.loc.proceedPurgeAndDeactivate
                    : (demoCount > 0 ? context.loc.permanentlyPurgeDemoData : context.loc.confirmPermanentPurge),
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );

    return result == true;
  }

  static Widget _buildBadge(String label, String value, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
        decoration: BoxDecoration(
          color: const Color(0xFF141417),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Column(
          children: [
            Text(value, style: TextStyle(color: color, fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 2),
            Text(
              label,
              style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 9, fontWeight: FontWeight.w600),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
