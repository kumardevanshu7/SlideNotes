import 'package:flutter/material.dart';
import '../services/auth_sync_service.dart';
import '../theme/app_theme.dart';

class ProfessionOption {
  final String label;
  final IconData icon;

  const ProfessionOption(this.label, this.icon);
}

const List<ProfessionOption> kProfessionOptions = [
  ProfessionOption('Student', Icons.school_outlined),
  ProfessionOption('Developer', Icons.code_rounded),
  ProfessionOption('Teacher', Icons.menu_book_rounded),
  ProfessionOption('Designer', Icons.palette_outlined),
  ProfessionOption('Creator', Icons.movie_creation_outlined),
  ProfessionOption('Entrepreneur', Icons.rocket_launch_outlined),
  ProfessionOption('Healthcare', Icons.medical_services_outlined),
  ProfessionOption('Other', Icons.work_outline_rounded),
];

const List<String> kGenderOptions = [
  'Male',
  'Female',
  'Non-binary',
  'Prefer not to say',
];

Future<bool?> showProfileOnboardingSheet({
  required BuildContext context,
  required AuthSyncService authSync,
  bool allowCancel = false,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    isDismissible: allowCancel,
    enableDrag: allowCancel,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _ProfileOnboardingSheet(
      authSync: authSync,
      allowCancel: allowCancel,
    ),
  );
}

class _ProfileOnboardingSheet extends StatefulWidget {
  final AuthSyncService authSync;
  final bool allowCancel;

  const _ProfileOnboardingSheet({
    required this.authSync,
    this.allowCancel = false,
  });

  @override
  State<_ProfileOnboardingSheet> createState() =>
      _ProfileOnboardingSheetState();
}

class _ProfileOnboardingSheetState extends State<_ProfileOnboardingSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _usernameController;
  late String _gender;
  late String _profession;
  String? _error;

  @override
  void initState() {
    super.initState();
    final u = widget.authSync.user;
    _nameController = TextEditingController(text: u?.displayName ?? '');
    final defaultHandle = (u?.username.isNotEmpty ?? false)
        ? u!.username
        : (u?.email.split('@').first ?? '').replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '');
    _usernameController = TextEditingController(text: defaultHandle);
    _gender = (u?.gender.isNotEmpty ?? false) ? u!.gender : kGenderOptions.first;
    _profession = (u?.profession.isNotEmpty ?? false)
        ? u!.profession
        : kProfessionOptions[1].label;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _usernameController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameController.text.trim();
    final handle = _usernameController.text.trim().replaceFirst('@', '');
    if (name.length < 2) {
      setState(() => _error = 'Please enter your name (at least 2 characters).');
      return;
    }
    if (!RegExp(r'^[a-zA-Z0-9_.]{3,24}$').hasMatch(handle)) {
      setState(
          () => _error = 'Username must be 3–24 letters, numbers, or _ .');
      return;
    }
    setState(() => _error = null);
    final ok = await widget.authSync.saveProfileOnboarding(
      displayName: name,
      username: handle,
      gender: _gender,
      profession: _profession,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _error = widget.authSync.lastError ??
            'Could not save your profile right now. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return AnimatedBuilder(
      animation: widget.authSync,
      builder: (context, _) {
        final busy = widget.authSync.isBusy;

        return Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: Container(
            decoration: BoxDecoration(
              color: canvasBg,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 16, 22, 26),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 42,
                        height: 4,
                        decoration: BoxDecoration(
                          color: borderSubtle,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.allowCancel
                                ? 'Edit Your Profile'
                                : 'Complete Your Profile',
                            style: TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.4,
                              color: inkPrimary,
                            ),
                          ),
                        ),
                        if (widget.allowCancel)
                          IconButton(
                            key: const Key('onboard_close_btn'),
                            onPressed: busy
                                ? null
                                : () => Navigator.of(context).pop(false),
                            icon: Icon(Icons.close_rounded, color: inkSecondary),
                            tooltip: 'Close',
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Tell us a bit about yourself to personalize Slide Notes.',
                      style: TextStyle(fontSize: 13, color: inkSecondary),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'Full Name',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: inkSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      key: const Key('onboard_name_field'),
                      controller: _nameController,
                      textCapitalization: TextCapitalization.words,
                      style: TextStyle(color: inkPrimary),
                      decoration: InputDecoration(
                        hintText: 'Enter your full name',
                        prefixIcon: const Icon(Icons.person_outline_rounded),
                        filled: true,
                        fillColor: softBg,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Username',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: inkSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      key: const Key('onboard_username_field'),
                      controller: _usernameController,
                      autocorrect: false,
                      style: TextStyle(color: inkPrimary),
                      decoration: InputDecoration(
                        hintText: 'username',
                        prefixText: '@',
                        prefixIcon: const Icon(Icons.alternate_email_rounded),
                        filled: true,
                        fillColor: softBg,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'Gender',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: kGenderOptions.map((g) {
                        final selected = g == _gender;
                        return FilterChip(
                          key: Key('onboard_gender_$g'),
                          label: Text(g),
                          selected: selected,
                          showCheckmark: false,
                          selectedColor: inkPrimary,
                          backgroundColor: softBg,
                          labelStyle: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: selected ? canvasBg : inkPrimary,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide.none,
                          ),
                          onSelected: (_) => setState(() => _gender = g),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'Profession',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: kProfessionOptions.map((opt) {
                        final selected = opt.label == _profession;
                        return FilterChip(
                          key: Key('onboard_prof_${opt.label}'),
                          avatar: Icon(
                            opt.icon,
                            size: 16,
                            color: selected ? Colors.white : inkSecondary,
                          ),
                          label: Text(opt.label),
                          selected: selected,
                          showCheckmark: false,
                          selectedColor: AppColors.vaultIndigo,
                          backgroundColor: softBg,
                          labelStyle: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: selected ? Colors.white : inkPrimary,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide.none,
                          ),
                          onSelected: (_) =>
                              setState(() => _profession = opt.label),
                        );
                      }).toList(),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      Text(
                        _error!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.unimpCoral,
                        ),
                      ),
                    ],
                    const SizedBox(height: 22),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        key: const Key('onboard_save_btn'),
                        style: FilledButton.styleFrom(
                          backgroundColor: inkPrimary,
                          foregroundColor: canvasBg,
                          padding: const EdgeInsets.symmetric(vertical: 15),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: busy ? null : _submit,
                        child: Text(
                          busy ? 'Saving...' : 'Save & Continue',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
