import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/profile/support_tickets_screen.dart';
import '../../repositories/auth_repository.dart';
import '../../services/user_access.dart';
import '../../theme.dart';

export '../../services/user_access.dart' show userAccessProvider;

/// Protect the destination itself as well as tab, link and button entry points.
/// A new restriction unmounts the protected subtree and disposes its listeners.
class AccessGuard extends ConsumerWidget {
  const AccessGuard({super.key, required this.scope, required this.child});

  final String scope;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allowed =
        ref.watch(userAccessProvider.select((a) => a.allows(scope)));
    return allowed ? child : RestrictedAccessScreen(scope: scope);
  }
}

bool allowModuleAccess(BuildContext context, WidgetRef ref, String scope) {
  final access = ref.read(userAccessProvider);
  if (access.allows(scope)) return true;
  if (!access.suspended && context.mounted) {
    Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) =>
          RestrictedAccessScreen(scope: scope, closeOnRestore: true),
    ));
  }
  return false;
}

/// Only public status and the optional release date are displayed. Internal
/// admin reasons and the original error body never reach this view.
class RestrictedAccessScreen extends ConsumerWidget {
  const RestrictedAccessScreen({
    super.key,
    this.scope = 'account',
    this.closeOnRestore = false,
  });

  final String scope;
  final bool closeOnRestore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(userAccessProvider);
    if (closeOnRestore) {
      ref.listen(userAccessProvider, (_, value) {
        if (value.allows(scope) && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.of(context).pop();
        }
      });
    }
    if (access.checking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final account = scope == 'account' || access.suspended;
    final expiry = access.restrictions[account ? 'account' : scope]?.toLocal();
    final theme = Theme.of(context);
    final title = access.unavailable
        ? 'Could not check access'
        : account
            ? 'Account suspended'
            : 'Access restricted';
    final message = access.unavailable
        ? 'Please check your connection and try again.'
        : account
            ? 'Your Gixbee account is currently suspended. You can still contact support for help.'
            : 'You cannot use ${accessModules[scope] ?? 'this module'} right now. Other permitted services are still available.';
    return Scaffold(
      appBar: account ? null : AppBar(title: const Text('Module access')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 36,
                  backgroundColor: context.gx.accent.withValues(alpha: .10),
                  child: Icon(Icons.lock_outline_rounded,
                      color: context.gx.accent, size: 34),
                ),
                const SizedBox(height: 20),
                Text(title,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                Text(message,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge),
                if (expiry != null) ...[
                  const SizedBox(height: 12),
                  Text(
                      'Until ${MaterialLocalizations.of(context).formatMediumDate(expiry)} · ${TimeOfDay.fromDateTime(expiry).format(context)}',
                      textAlign: TextAlign.center),
                ],
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                        builder: (_) => const SupportTicketsScreen()),
                  ),
                  icon: const Icon(Icons.support_agent_rounded),
                  label: const Text('Contact support'),
                ),
                TextButton.icon(
                  onPressed: () =>
                      ref.read(userAccessProvider.notifier).refresh(),
                  icon: const Icon(Icons.refresh),
                  label: Text(access.unavailable ? 'Try again' : 'Check again'),
                ),
                if (account)
                  TextButton(
                    onPressed: () => forceLogoutToWelcomeFromWidget(ref),
                    child: const Text('Sign out'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
