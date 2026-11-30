import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:tuya_flutter_ha_sdk/tuya_flutter_ha_sdk.dart';
import '../main.dart' show sdkInitialised;
import '../services/auth_storage.dart';
import 'home_screen_page.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _isRegister = true;
  bool _obscurePassword = true;

  String? _validateUsername(String? value) {
    if (value == null || value.trim().isEmpty) return 'Username is required';
    if (value.trim().length < 3) return 'Must be at least 3 characters';
    return null;
  }

  String? _validatePassword(String? value) {
    if (value == null || value.isEmpty) return 'Password is required';
    if (value.length < 6) return 'Must be at least 6 characters';
    return null;
  }

  String? _validateConfirmPassword(String? value) {
    if (!_isRegister) return null;
    if (value != _passwordController.text) return 'Passwords do not match';
    return null;
  }

  Future<void> _submit() async {
    if (!sdkInitialised) {
      _showSnackBar(
        'SDK not ready. Check security configuration on Tuya platform.',
      );
      return;
    }

    if (!_formKey.currentState!.validate()) return;

    final username = _usernameController.text.trim();
    final password = _passwordController.text;

    context.loaderOverlay.show();

    try {
      await TuyaFlutterHaSdk.loginWithUid(
        countryCode: '91',
        uid: username,
        password: password,
        createHome: true,
      );

      await AuthStorage.instance.saveCredentials(
        username: username,
        password: password,
      );

      if (!mounted) return;

      context.loaderOverlay.hide();

      if (_isRegister) {
        // Registration success
        _showSnackBar("Registration Successful");

        setState(() {
          _isRegister = false;
          _passwordController.clear();
          _confirmPasswordController.clear();
        });
      } else {
        // Login success
        _showSnackBar("Login Successful");

        await Future.delayed(const Duration(milliseconds: 500));

        if (mounted) {
          context.go('/home');
        }
      }

    } catch (e) {
      if (!mounted) return;

      context.loaderOverlay.hide();

      debugPrint("Tuya Auth Error: $e");

      _showSnackBar(
        _isRegister
            ? "Registration Failed"
            : "Login Failed",
      );
    }
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Container(
        width: double.infinity,
        height: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 25),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Color(0xFF000000),
              Color(0xFF1C1C1C),
              Color(0xFF2E2E2E),
            ],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            child: Form(
              key: _formKey,
              child: Column(
                children: [
                  const SizedBox(height: 80),

                  const Icon(
                    Icons.home_rounded,
                    size: 80,
                    color: Color(0xFFE0E0E0),
                  ),

                  const SizedBox(height: 10),

                  const Text(
                    "Smart Home",
                    style: TextStyle(
                      fontSize: 26,
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  const SizedBox(height: 5),

                  Text(
                    _isRegister
                        ? "Create your account to get started"
                        : "Welcome back! Sign in to continue",
                    style: TextStyle(color: Colors.grey[400]),
                  ),

                  const SizedBox(height: 30),

                  Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          onPressed: () {
                            setState(() => _isRegister = true);
                          },
                          child: Text(
                            "Register",
                            style: TextStyle(
                              color: _isRegister
                                  ? Colors.white
                                  : Colors.grey,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: TextButton(
                          onPressed: () {
                            setState(() => _isRegister = false);
                          },
                          child: Text(
                            "Sign In",
                            style: TextStyle(
                              color: !_isRegister
                                  ? Colors.white
                                  : Colors.grey,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 20),

                  _buildTextField(
                    hint: "Username",
                    icon: Icons.person,
                    controller: _usernameController,
                    validator: _validateUsername,
                  ),

                  const SizedBox(height: 15),

                  _buildTextField(
                    hint: "Password",
                    icon: Icons.lock,
                    controller: _passwordController,
                    validator: _validatePassword,
                    isPassword: true,
                  ),

                  if (_isRegister) ...[
                    const SizedBox(height: 15),
                    _buildTextField(
                      hint: "Confirm Password",
                      icon: Icons.lock_outline,
                      controller: _confirmPasswordController,
                      validator: _validateConfirmPassword,
                      isPassword: true,
                    ),
                  ],

                  const SizedBox(height: 25),

                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: const Color(0xFFE0E0E0),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _submit,
                      child: Text(
                        _isRegister
                            ? "Create Account"
                            : "Sign In",
                        style: const TextStyle(
                          color: Colors.black,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 20),

                  TextButton(
                    onPressed: () {
                      setState(() {
                        _isRegister = !_isRegister;
                      });
                    },
                    child: Text(
                      _isRegister
                          ? "Already have an account? Sign In"
                          : "Don't have an account? Register",
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTextField({
    required String hint,
    required IconData icon,
    required TextEditingController controller,
    required String? Function(String?) validator,
    bool isPassword = false,
  }) {
    return TextFormField(
      controller: controller,
      validator: validator,
      obscureText: isPassword ? _obscurePassword : false,
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        prefixIcon: Icon(icon, color: Colors.grey[400]),
        hintText: hint,
        hintStyle: TextStyle(color: Colors.grey[500]),
        filled: true,
        fillColor: const Color(0xFF2A2A2A),

        suffixIcon: isPassword
            ? IconButton(
          icon: Icon(
            _obscurePassword
                ? Icons.visibility
                : Icons.visibility_off,
            color: Colors.grey[400],
          ),
          onPressed: () {
            setState(() {
              _obscurePassword = !_obscurePassword;
            });
          },
        )
            : null,

        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),

        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: Colors.grey.shade800,
          ),
        ),

        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(
            color: Color(0xFFE0E0E0),
            width: 2,
          ),
        ),
      ),
    );
  }
}
