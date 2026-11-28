import 'package:expense_mate/Feature/pin/view/pin_setup_view.dart';
import 'package:expense_mate/Core/service/pin_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:expense_mate/Core/routes/app_routes.dart';
import 'package:expense_mate/Feature/pin/view/pin_lock_view.dart';

class AuthController extends GetxController {
  final SupabaseClient _supabase = Supabase.instance.client;

  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  final nameController = TextEditingController();
  final newPasswordController = TextEditingController();
  final confirmPasswordController = TextEditingController();

  final obscureNewPassword = true.obs;
  final obscureConfirmPassword = true.obs;

  final isLoading = false.obs;
  final obscurePassword = true.obs;

  User? get currentUser => _supabase.auth.currentUser;

  Future<void> signUp() async {
    final name = nameController.text.trim();
    final email = emailController.text.trim();
    final password = passwordController.text.trim();

    if (name.isEmpty) {
      _showError('Please enter your name');
      return;
    }

    if (email.isEmpty) {
      _showError('Please enter your email');
      return;
    }

    if (password.isEmpty) {
      _showError('Please enter your password');
      return;
    }

    if (password.length < 6) {
      _showError('Password must be at least 6 characters');
      return;
    }

    try {
      isLoading.value = true;

      final response = await _supabase.auth.signUp(
        email: email,
        password: password,
        data: {'name': name},
      );

      if (response.user != null) {
        Get.snackbar(
          'Success'.tr,
          'Account created successfully'.tr,
          snackPosition: SnackPosition.BOTTOM,
        );

        // Straight in if a PIN already exists on this phone, otherwise
        // offer to create one. Skipping is allowed, so signing in never
        // becomes a two-step affair for someone who does not want it.
        if (_supabase.auth.currentSession == null) {
          // Email confirmation is required before PIN setup.
          Get.offAllNamed(AppRoutes.login);
          return;
        }

        try {
          final hasPin = await PinService.instance.hasPinOnServer();

          if (hasPin) {
            Get.offAllNamed(
              AppRoutes.pinLock,
              arguments: {PinLockView.argNextRoute: AppRoutes.home},
            );
          } else {
            Get.offAllNamed(
              AppRoutes.pinSetup,
              arguments: {
                PinSetupView.argNextRoute: AppRoutes.home,
                PinSetupView.argCanSkip: false,
              },
            );
          }
        } catch (e) {
          debugPrint('SIGNUP PIN STATUS ERROR: $e');

          Get.snackbar(
            'Connection Error',
            'Unable to check PIN status. Please try again.',
            snackPosition: SnackPosition.BOTTOM,
          );
        }
      }
    } on AuthException catch (e) {
      _showError(e.message);
    } catch (e) {
      _showError('Something went wrong. Please try again.');
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> login() async {
    final email = emailController.text.trim();
    final password = passwordController.text.trim();

    if (email.isEmpty) {
      _showError('Please enter your email');
      return;
    }

    if (password.isEmpty) {
      _showError('Please enter your password');
      return;
    }

    try {
      isLoading.value = true;

      final response = await _supabase.auth.signInWithPassword(
        email: email,
        password: password,
      );

      if (response.user != null) {
        Get.snackbar(
          'Welcome',
          'Login successful',
          snackPosition: SnackPosition.BOTTOM,
        );

        try {
          final hasPin = await PinService.instance.hasPinOnServer();

          if (hasPin) {
            Get.offAllNamed(
              AppRoutes.pinLock,
              arguments: {PinLockView.argNextRoute: AppRoutes.home},
            );
          } else {
            Get.offAllNamed(
              AppRoutes.pinSetup,
              arguments: {
                PinSetupView.argNextRoute: AppRoutes.home,
                PinSetupView.argCanSkip: false,
              },
            );
          }
        } catch (e) {
          debugPrint('LOGIN PIN STATUS ERROR: $e');

          Get.snackbar(
            'Connection Error',
            'Unable to check your PIN. Please try again.',
            snackPosition: SnackPosition.BOTTOM,
          );
        }
      }
    } on AuthException catch (e) {
      _showError(e.message);
    } catch (e) {
      _showError('Something went wrong. Please try again.');
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> logout() async {
    try {
      await _supabase.auth.signOut();

      Get.offAllNamed(AppRoutes.login);
    } on AuthException catch (e) {
      _showError(e.message);
    } catch (e) {
      _showError('Unable to logout. Please try again.');
    }
  }

  Future<void> resetPassword(String email) async {
    final trimmedEmail = email.trim();

    if (trimmedEmail.isEmpty) {
      _showError('Please enter your email');
      return;
    }

    try {
      isLoading.value = true;

      await _supabase.auth.resetPasswordForEmail(
        trimmedEmail,
        redirectTo: 'com.innovexa.expensemate://reset-password',
      );

      Get.snackbar(
        'Email Sent'.tr,
        'Check your email for the password reset link.'.tr,
        snackPosition: SnackPosition.BOTTOM,
      );
    } on AuthException catch (e) {
      _showError(e.message);
    } catch (e) {
      _showError('Something went wrong. Please try again.');
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> updatePassword() async {
    final newPassword = newPasswordController.text.trim();
    final confirmPassword = confirmPasswordController.text.trim();

    if (newPassword.isEmpty) {
      _showError('Please enter your new password');
      return;
    }

    if (newPassword.length < 6) {
      _showError('Password must be at least 6 characters');
      return;
    }

    if (confirmPassword.isEmpty) {
      _showError('Please confirm your password');
      return;
    }

    if (newPassword != confirmPassword) {
      _showError('Passwords do not match');
      return;
    }

    try {
      isLoading.value = true;

      await _supabase.auth.updateUser(UserAttributes(password: newPassword));

      await _supabase.auth.signOut();

      Get.snackbar(
        'Success',
        'Your password has been updated successfully.',
        snackPosition: SnackPosition.BOTTOM,
      );

      Get.offAllNamed(AppRoutes.login);
    } on AuthException catch (e) {
      _showError(e.message);
    } catch (e) {
      _showError('Something went wrong. Please try again.');
    } finally {
      isLoading.value = false;
    }
  }

  void togglePasswordVisibility() {
    obscurePassword.value = !obscurePassword.value;
  }

  void toggleNewPasswordVisibility() {
    obscureNewPassword.value = !obscureNewPassword.value;
  }

  void toggleConfirmPasswordVisibility() {
    obscureConfirmPassword.value = !obscureConfirmPassword.value;
  }

  void _showError(String message) {
    Get.snackbar(
      'Error'.tr,
      message.tr,
      snackPosition: SnackPosition.BOTTOM,
      backgroundColor: Colors.red,
      colorText: Colors.white,
    );
  }

  @override
  void onClose() {
    emailController.dispose();
    passwordController.dispose();
    nameController.dispose();
    newPasswordController.dispose();
    confirmPasswordController.dispose();

    super.onClose();
  }
}
