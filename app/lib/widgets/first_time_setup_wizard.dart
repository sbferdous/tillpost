import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/pos_api_service.dart';

class FirstTimeSetupWizard extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback onSetupCompleted;

  const FirstTimeSetupWizard({
    super.key,
    required this.apiService,
    required this.onSetupCompleted,
  });

  @override
  State<FirstTimeSetupWizard> createState() => _FirstTimeSetupWizardState();
}

class _FirstTimeSetupWizardState extends State<FirstTimeSetupWizard> {
  int _currentStep = 0;
  bool _isSubmitting = false;
  String? _errorMessage;

  // Step 1: Bootstrap Secret
  final _bootstrapController = TextEditingController();

  // Step 2: Shop Owner
  final _ownerNameController = TextEditingController();
  final _ownerUsernameController = TextEditingController();
  final _ownerPasswordController = TextEditingController();
  final _ownerConfirmPasswordController = TextEditingController();
  bool _obscureOwnerPassword = true;

  // Step 3: Master Control
  final _masterPasswordController = TextEditingController();
  final _masterConfirmPasswordController = TextEditingController();
  bool _obscureMasterPassword = true;

  // Step 4: Cashiers
  final List<Map<String, TextEditingController>> _cashierControllers = [
    {
      'name': TextEditingController(text: 'Primary Cashier'),
      'pin': TextEditingController(),
      'confirmPin': TextEditingController(),
      'designation': TextEditingController(text: 'Cashier'),
    }
  ];

  // Step 4: Shop profile (saved right after the store is initialized)
  final _shopNameController = TextEditingController();
  final _shopAddressController = TextEditingController();
  final _shopHelplineController = TextEditingController();
  String? _shopSaveWarning;

  // Step 6: Recovery
  List<String> _recoveryCodes = [];
  bool _recoveryCodesConfirmed = false;

  @override
  void dispose() {
    _bootstrapController.dispose();
    _ownerNameController.dispose();
    _ownerUsernameController.dispose();
    _ownerPasswordController.dispose();
    _ownerConfirmPasswordController.dispose();
    _masterPasswordController.dispose();
    _masterConfirmPasswordController.dispose();
    _shopNameController.dispose();
    _shopAddressController.dispose();
    _shopHelplineController.dispose();
    for (var c in _cashierControllers) {
      c['name']?.dispose();
      c['pin']?.dispose();
      c['confirmPin']?.dispose();
      c['designation']?.dispose();
    }
    super.dispose();
  }

  void _addCashierRow() {
    setState(() {
      _cashierControllers.add({
        'name': TextEditingController(),
        'pin': TextEditingController(),
        'confirmPin': TextEditingController(),
        'designation': TextEditingController(text: 'Cashier'),
      });
    });
  }

  void _removeCashierRow(int index) {
    if (_cashierControllers.length <= 1) return;
    setState(() {
      final removed = _cashierControllers.removeAt(index);
      removed['name']?.dispose();
      removed['pin']?.dispose();
      removed['confirmPin']?.dispose();
      removed['designation']?.dispose();
    });
  }

  bool _isPasswordStrong(String pass) {
    if (pass.length < 8) return false;
    final hasLetter = pass.contains(RegExp(r'[a-zA-Z]'));
    final hasDigit = pass.contains(RegExp(r'[0-9]'));
    return hasLetter && hasDigit;
  }

  Future<void> _handleNext() async {
    setState(() => _errorMessage = null);

    if (_currentStep == 0) {
      final secret = _bootstrapController.text.trim();
      if (secret.isEmpty) {
        setState(() => _errorMessage = 'Please enter the Installation Bootstrap Secret from your server console.');
        return;
      }
      setState(() => _currentStep = 1);
    } else if (_currentStep == 1) {
      final name = _ownerNameController.text.trim();
      final user = _ownerUsernameController.text.trim();
      final pass = _ownerPasswordController.text;
      final confirm = _ownerConfirmPasswordController.text;

      if (name.length < 2) {
        setState(() => _errorMessage = 'Shop Owner full name must be at least 2 characters.');
        return;
      }
      if (user.length < 3) {
        setState(() => _errorMessage = 'Username must be at least 3 characters.');
        return;
      }
      if (!_isPasswordStrong(pass)) {
        setState(() => _errorMessage = 'Password must be at least 8 characters and include both letters and numbers.');
        return;
      }
      if (pass != confirm) {
        setState(() => _errorMessage = 'Passwords do not match.');
        return;
      }
      setState(() => _currentStep = 2);
    } else if (_currentStep == 2) {
      final masterPass = _masterPasswordController.text;
      final masterConfirm = _masterConfirmPasswordController.text;

      if (!_isPasswordStrong(masterPass)) {
        setState(() => _errorMessage = 'Master Control password must be at least 8 characters with letters and numbers.');
        return;
      }
      if (masterPass == _ownerPasswordController.text) {
        setState(() => _errorMessage = 'Master Control password must be different from Shop Owner password.');
        return;
      }
      if (masterPass != masterConfirm) {
        setState(() => _errorMessage = 'Master Control passwords do not match.');
        return;
      }
      setState(() => _currentStep = 3);
    } else if (_currentStep == 3) {
      if (_shopNameController.text.trim().length < 2) {
        setState(() => _errorMessage = 'Shop name is required (it heads every receipt).');
        return;
      }
      setState(() => _currentStep = 4);
    } else if (_currentStep == 4) {
      final seenPins = <String>{};
      for (int i = 0; i < _cashierControllers.length; i++) {
        final c = _cashierControllers[i];
        final cName = c['name']!.text.trim();
        final cPin = c['pin']!.text.trim();
        final cConfirm = c['confirmPin']!.text.trim();

        if (cName.length < 2) {
          setState(() => _errorMessage = 'Cashier #${i + 1} name is required.');
          return;
        }
        if (!RegExp(r'^\d{6}$').hasMatch(cPin)) {
          setState(() => _errorMessage = "Cashier '$cName' PIN must be exactly 6 numeric digits.");
          return;
        }
        if (cPin != cConfirm) {
          setState(() => _errorMessage = "PIN confirmation does not match for '$cName'.");
          return;
        }
        if (seenPins.contains(cPin)) {
          setState(() => _errorMessage = 'Duplicate PIN detected. Every cashier must have a unique PIN.');
          return;
        }
        seenPins.add(cPin);
      }

      // Execute setup on backend
      await _executeSetup();
    } else if (_currentStep == 5) {
      if (!_recoveryCodesConfirmed) {
        setState(() => _errorMessage = 'Please confirm that you have saved these recovery codes.');
        return;
      }
      setState(() => _currentStep = 6);
    } else if (_currentStep == 6) {
      widget.onSetupCompleted();
    }
  }

  Future<void> _executeSetup() async {
    if (!widget.apiService.config.isConfigured || widget.apiService.baseUrl.isEmpty) {
      setState(() {
        _isSubmitting = false;
        _errorMessage = 'Environment backend URL is not configured. Please select or configure an environment first.';
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    final cashiersPayload = _cashierControllers.map((c) {
      return {
        'name': c['name']!.text.trim(),
        'pin': c['pin']!.text.trim(),
        'designation': c['designation']!.text.trim().isEmpty ? 'Cashier' : c['designation']!.text.trim(),
      };
    }).toList();

    try {
      final res = await widget.apiService.setupFirstTime(
        bootstrapSecret: _bootstrapController.text.trim(),
        ownerName: _ownerNameController.text.trim(),
        ownerUsername: _ownerUsernameController.text.trim(),
        ownerPassword: _ownerPasswordController.text,
        masterPassword: _masterPasswordController.text,
        cashiers: cashiersPayload,
      );

      final codes = (res['recovery_codes'] as List<dynamic>?)?.map((c) => c.toString()).toList() ?? [];
      try {
        await widget.apiService.updateShopInfo({
          'shop_name': _shopNameController.text.trim(),
          'full_address': _shopAddressController.text.trim(),
          'phone': _shopHelplineController.text.trim(),
        });
      } catch (e) {
        // The store is already initialized; don't block on the profile, it can be fixed in Settings.
        _shopSaveWarning = 'Shop profile not saved ($e). Set it later in Settings → About Shop.';
      }

      if (mounted) {
        setState(() {
          _recoveryCodes = codes;
          _isSubmitting = false;
          _currentStep = 5; // Move to Recovery Codes step
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = e is PosApiException ? e.message : 'Setup error: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF1F1F23),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFF374151), width: 1.5),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Container(
        width: 720,
        constraints: const BoxConstraints(maxHeight: 680),
        padding: const EdgeInsets.all(28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE11D48).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.rocket_launch, color: Color(0xFFE11D48), size: 26),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'TILLPOST — FIRST-TIME SETUP',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.8,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Step ${_currentStep + 1} of 7: ${_getStepTitle(_currentStep)}',
                        style: const TextStyle(color: Color(0xFF9CA3AF), fontSize: 13),
                      ),
                    ],
                  ),
                ),
                _buildEnvironmentBadge(),
              ],
            ),
            const SizedBox(height: 16),

            // Step Progress Bar
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: (_currentStep + 1) / 7,
                backgroundColor: const Color(0xFF374151),
                valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFE11D48)),
                minHeight: 6,
              ),
            ),
            const SizedBox(height: 20),

            // Step Content
            Expanded(
              child: SingleChildScrollView(
                child: _buildCurrentStepContent(),
              ),
            ),

            if (_errorMessage != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.redAccent.withValues(alpha: 0.5)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline, color: Colors.redAccent, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: const TextStyle(color: Colors.redAccent, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),

            // Navigation Buttons
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (_currentStep > 0 && _currentStep < 5)
                  OutlinedButton.icon(
                    onPressed: _isSubmitting ? null : () => setState(() => _currentStep--),
                    icon: const Icon(Icons.arrow_back, size: 16),
                    label: const Text('Back'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF9CA3AF),
                      side: const BorderSide(color: Color(0xFF4B5563)),
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    ),
                  )
                else
                  const SizedBox.shrink(),
                ElevatedButton(
                  key: const ValueKey('setup_wizard_next_btn'),
                  onPressed: _isSubmitting ? null : _handleNext,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFE11D48),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: _isSubmitting
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : Text(
                          _currentStep == 4
                              ? 'Initialize Store'
                              : (_currentStep == 6 ? 'Open POS Login' : 'Continue'),
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _getStepTitle(int step) {
    switch (step) {
      case 0:
        return 'Server & Environment Verification';
      case 1:
        return 'Shop Owner Account';
      case 2:
        return 'Master Control Elevation Password';
      case 3:
        return 'Shop Profile';
      case 4:
        return 'Cashier Onboarding';
      case 5:
        return 'One-Time Recovery Codes';
      case 6:
        return 'Setup Complete';
      default:
        return '';
    }
  }

  Widget _buildEnvironmentBadge() {
    final config = widget.apiService.config;
    final isTest = config.environment == TillpostEnvironment.test;
    final isUnconfigured = !config.isConfigured || widget.apiService.baseUrl.isEmpty;
    final color = isUnconfigured
        ? const Color(0xFFF43F5E)
        : (isTest ? const Color(0xFFF59E0B) : const Color(0xFF10B981));
    final label = isUnconfigured
        ? 'UNCONFIGURED'
        : (isTest ? 'TEST SANDBOX' : 'PRODUCTION');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        '$label (${widget.apiService.baseUrl.isNotEmpty ? widget.apiService.baseUrl : "NO URL"})',
        style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold),
      ),
    );
  }

  Widget _buildCurrentStepContent() {
    switch (_currentStep) {
      case 0:
        return _buildStep1Bootstrap();
      case 1:
        return _buildStep2Owner();
      case 2:
        return _buildStep3Master();
      case 3:
        return _buildShopProfileStep();
      case 4:
        return _buildStep4Cashiers();
      case 5:
        return _buildStep5Recovery();
      case 6:
        return _buildStep6Completion();
      default:
        return const SizedBox.shrink();
    }
  }

  // STEP 1: Bootstrap Secret
  Widget _buildStep1Bootstrap() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF27272A),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF404040)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.shield, color: Color(0xFF60A5FA), size: 20),
                  SizedBox(width: 8),
                  Text('LAN Hijacking Defense', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'To prevent unauthorized initialization over the local store network, '
                'enter the cryptographically random One-Time Bootstrap Secret generated during server installation.',
                style: TextStyle(color: Colors.grey.shade400, fontSize: 13, height: 1.4),
              ),
              const SizedBox(height: 8),
              Text(
                'Console command: bench --site tillpost.localhost execute tillpost.api.auth.print_bootstrap_secret',
                style: TextStyle(color: Colors.grey.shade500, fontSize: 11, fontFamily: 'monospace'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const Text('Installation Bootstrap Secret', style: TextStyle(color: Color(0xFFD1D5DB), fontWeight: FontWeight.w600, fontSize: 13)),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('setup_bootstrap_secret_field'),
          controller: _bootstrapController,
          style: const TextStyle(color: Colors.white, fontFamily: 'monospace'),
          decoration: InputDecoration(
            hintText: 'FERI-BOOT-XXXXXXXXXXXXXXXX...',
            hintStyle: TextStyle(color: Colors.grey.shade600),
            prefixIcon: const Icon(Icons.key, color: Color(0xFF9CA3AF), size: 20),
            filled: true,
            fillColor: const Color(0xFF27272A),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF404040))),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF404040))),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFE11D48))),
          ),
        ),
      ],
    );
  }

  // STEP 2: Shop Owner
  Widget _buildStep2Owner() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Full Name', style: TextStyle(color: Color(0xFFD1D5DB), fontWeight: FontWeight.w600, fontSize: 13)),
        const SizedBox(height: 6),
        TextField(
          key: const ValueKey('setup_owner_name_field'),
          controller: _ownerNameController,
          style: const TextStyle(color: Colors.white),
          decoration: _inputDecoration('e.g. Farzana Rahman', Icons.person),
        ),
        const SizedBox(height: 14),
        const Text('Owner Username / Email', style: TextStyle(color: Color(0xFFD1D5DB), fontWeight: FontWeight.w600, fontSize: 13)),
        const SizedBox(height: 6),
        TextField(
          key: const ValueKey('setup_owner_username_field'),
          controller: _ownerUsernameController,
          style: const TextStyle(color: Colors.white),
          decoration: _inputDecoration('e.g. owner or owner@store.com', Icons.alternate_email),
        ),
        const SizedBox(height: 14),
        const Text('Owner Password', style: TextStyle(color: Color(0xFFD1D5DB), fontWeight: FontWeight.w600, fontSize: 13)),
        const SizedBox(height: 6),
        TextField(
          key: const ValueKey('setup_owner_password_field'),
          controller: _ownerPasswordController,
          obscureText: _obscureOwnerPassword,
          style: const TextStyle(color: Colors.white),
          decoration: _inputDecoration(
            'Minimum 8 characters with letters & numbers',
            Icons.lock,
            suffix: IconButton(
              icon: Icon(_obscureOwnerPassword ? Icons.visibility_off : Icons.visibility, color: Colors.grey),
              onPressed: () => setState(() => _obscureOwnerPassword = !_obscureOwnerPassword),
            ),
          ),
        ),
        const SizedBox(height: 14),
        const Text('Confirm Owner Password', style: TextStyle(color: Color(0xFFD1D5DB), fontWeight: FontWeight.w600, fontSize: 13)),
        const SizedBox(height: 6),
        TextField(
          key: const ValueKey('setup_owner_confirm_password_field'),
          controller: _ownerConfirmPasswordController,
          obscureText: _obscureOwnerPassword,
          style: const TextStyle(color: Colors.white),
          decoration: _inputDecoration('Re-enter password', Icons.lock_outline),
        ),
      ],
    );
  }

  // STEP 3: Master Control
  Widget _buildStep3Master() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF27272A),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF404040)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.admin_panel_settings, color: Color(0xFFEAB308), size: 20),
                  SizedBox(width: 8),
                  Text('Supervisor Elevation Security', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Master Control protects destructive shop operations, including item deletions, '
                'inventory overrides, and emergency sale cancellations. It must use a strong password distinct from the Shop Owner login.',
                style: TextStyle(color: Colors.grey.shade400, fontSize: 13, height: 1.4),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const Text('Master Control Password', style: TextStyle(color: Color(0xFFD1D5DB), fontWeight: FontWeight.w600, fontSize: 13)),
        const SizedBox(height: 6),
        TextField(
          key: const ValueKey('setup_master_password_field'),
          controller: _masterPasswordController,
          obscureText: _obscureMasterPassword,
          style: const TextStyle(color: Colors.white),
          decoration: _inputDecoration(
            'Strong supervisor password (min 8 chars)',
            Icons.vpn_key,
            suffix: IconButton(
              icon: Icon(_obscureMasterPassword ? Icons.visibility_off : Icons.visibility, color: Colors.grey),
              onPressed: () => setState(() => _obscureMasterPassword = !_obscureMasterPassword),
            ),
          ),
        ),
        const SizedBox(height: 14),
        const Text('Confirm Master Control Password', style: TextStyle(color: Color(0xFFD1D5DB), fontWeight: FontWeight.w600, fontSize: 13)),
        const SizedBox(height: 6),
        TextField(
          key: const ValueKey('setup_master_confirm_password_field'),
          controller: _masterConfirmPasswordController,
          obscureText: _obscureMasterPassword,
          style: const TextStyle(color: Colors.white),
          decoration: _inputDecoration('Re-enter Master Control password', Icons.vpn_key_outlined),
        ),
      ],
    );
  }

  // STEP 4: Shop profile
  Widget _buildShopProfileStep() {
    Widget field(String label, TextEditingController c, String hint, IconData icon, String key,
            {TextInputType? keyboard}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(color: Color(0xFFD1D5DB), fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 6),
            TextField(
              key: ValueKey(key),
              controller: c,
              keyboardType: keyboard,
              style: const TextStyle(color: Colors.white),
              decoration: _inputDecoration(hint, icon),
            ),
          ]),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Printed on every receipt and sent with digital receipts.',
            style: TextStyle(color: Colors.grey.shade400, fontSize: 13)),
        const SizedBox(height: 16),
        field('Shop Name', _shopNameController, 'e.g. Tillpost Boutique', Icons.storefront, 'setup_shop_name_field'),
        field('Address', _shopAddressController, 'e.g. 12 College Road, Demo Town', Icons.place_outlined,
            'setup_shop_address_field'),
        field('Helpline', _shopHelplineController, 'e.g. 01711-000000', Icons.phone_outlined, 'setup_shop_phone_field',
            keyboard: TextInputType.phone),
      ],
    );
  }

  // STEP 5: Cashiers
  Widget _buildStep4Cashiers() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Individual Cashier Accounts',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
            ),
            TextButton.icon(
              onPressed: _addCashierRow,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add Cashier'),
              style: TextButton.styleFrom(foregroundColor: const Color(0xFFE11D48)),
            ),
          ],
        ),
        const SizedBox(height: 10),
        ...List.generate(_cashierControllers.length, (idx) {
          final c = _cashierControllers[idx];
          return Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF27272A),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF404040)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Cashier #${idx + 1}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                    if (_cashierControllers.length > 1)
                      IconButton(
                        icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 20),
                        onPressed: () => _removeCashierRow(idx),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: c['name'],
                        style: const TextStyle(color: Colors.white),
                        decoration: _inputDecoration('Staff Full Name', Icons.badge),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: DropdownButtonFormField<String>(
                        initialValue: c['designation']!.text.isEmpty ? 'Cashier' : c['designation']!.text,
                        dropdownColor: const Color(0xFF27272A),
                        style: const TextStyle(color: Colors.white),
                        decoration: _inputDecoration('Role', Icons.work_outline),
                        items: const [
                          DropdownMenuItem(value: 'Cashier', child: Text('Cashier')),
                          DropdownMenuItem(value: 'Supervisor', child: Text('Supervisor')),
                        ],
                        onChanged: (val) {
                          if (val != null) setState(() => c['designation']!.text = val);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: c['pin'],
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        obscureText: true,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        style: const TextStyle(color: Colors.white, letterSpacing: 4),
                        decoration: _inputDecoration('6-digit PIN', Icons.pin).copyWith(counterText: ''),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: c['confirmPin'],
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        obscureText: true,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        style: const TextStyle(color: Colors.white, letterSpacing: 4),
                        decoration: _inputDecoration('Confirm PIN', Icons.pin).copyWith(counterText: ''),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  // STEP 5: Recovery
  Widget _buildStep5Recovery() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF1E3A8A).withValues(alpha: 0.2),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF3B82F6).withValues(alpha: 0.5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.verified_user, color: Color(0xFF60A5FA), size: 22),
                  SizedBox(width: 10),
                  Text('One-Time Emergency Recovery Codes', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Save these 10 emergency recovery codes in a secure location (e.g. password vault or printed copy). '
                'Each code can be used exactly once to reset the Shop Owner or Master Control passwords if forgotten.',
                style: TextStyle(color: Colors.grey.shade300, fontSize: 13, height: 1.4),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Generated Recovery Codes:', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _recoveryCodes.join('\n')));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Recovery codes copied to clipboard.')),
                );
              },
              icon: const Icon(Icons.copy, size: 16),
              label: const Text('Copy All Codes'),
              style: TextButton.styleFrom(foregroundColor: const Color(0xFF60A5FA)),
            ),
          ],
        ),
        const SizedBox(height: 10),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            childAspectRatio: 4.5,
            crossAxisSpacing: 12,
            mainAxisSpacing: 10,
          ),
          itemCount: _recoveryCodes.length,
          itemBuilder: (ctx, idx) {
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF27272A),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFF404040)),
              ),
              alignment: Alignment.centerLeft,
              child: Text(
                '#${idx + 1}.  ${_recoveryCodes[idx]}',
                style: const TextStyle(color: Color(0xFFF3F4F6), fontFamily: 'monospace', fontWeight: FontWeight.bold, fontSize: 13),
              ),
            );
          },
        ),
        const SizedBox(height: 20),
        CheckboxListTile(
          value: _recoveryCodesConfirmed,
          onChanged: (val) => setState(() => _recoveryCodesConfirmed = val ?? false),
          title: const Text(
            'I have securely saved these 10 recovery codes. I understand they will never be displayed again.',
            style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
          ),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          activeColor: const Color(0xFFE11D48),
        ),
      ],
    );
  }

  // STEP 6: Completion
  Widget _buildStep6Completion() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (_shopSaveWarning != null)
          Text(_shopSaveWarning!, style: const TextStyle(color: Color(0xFFF59E0B), fontSize: 12)),
        const SizedBox(height: 30),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF10B981).withValues(alpha: 0.15),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.check_circle, color: Color(0xFF10B981), size: 60),
        ),
        const SizedBox(height: 20),
        const Text(
          'Tillpost is Ready for Business!',
          style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 10),
        Text(
          'Your shop owner credentials, Master Control elevation password, and ${_cashierControllers.length} cashier account(s) have been configured.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.grey.shade400, fontSize: 14, height: 1.4),
        ),
        const SizedBox(height: 30),
      ],
    );
  }

  InputDecoration _inputDecoration(String hint, IconData icon, {Widget? suffix}) {
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(color: Colors.grey.shade600, fontSize: 13),
      prefixIcon: Icon(icon, color: const Color(0xFF9CA3AF), size: 18),
      suffixIcon: suffix,
      filled: true,
      fillColor: const Color(0xFF27272A),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF404040))),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF404040))),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFE11D48))),
    );
  }
}
