import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:mymediascanner/presentation/widgets/app_scaffold.dart';

/// Sends the Android back gesture to the branch a screen was entered from,
/// instead of letting it close the app.
///
/// Wraps the *root* screen of each `StatefulShellBranch`. Every branch roots
/// its own navigator, so once a branch's nested routes have popped there is
/// nothing left to pop and back would otherwise fall through to
/// `SystemNavigator.pop()` — closing the app from Settings, Shelves,
/// Wishlist and the rest.
///
/// It has to sit *inside* the branch, and it only works together with
/// [ShellBackScope] around the shell. On Android 15+ the OS hands a back
/// press to Flutter only if the framework last told it that it could handle
/// one (`SystemNavigator.setFrameworkHandlesBack`). That flag comes from the
/// last `NavigationNotification` to arrive, and each navigator and route
/// sends its own when something about it changes. Switching back to a branch
/// that is already mounted changes only the root navigator, which answers for
/// the route holding the shell; this guard's route has not changed and says
/// nothing. [ShellBackScope] gives the root navigator the same answer as this
/// guard, so whichever notification arrives last is right. Without it, back
/// from Library closed the app once Shelves or any other branch had been
/// visited. While the shell's scope says "don't pop", the root navigator also
/// turns a "can't handle" coming up from a branch into "can", so in widget
/// tests the shell scope alone is enough. A guard around the shell alone
/// (#116) nonetheless let back close the app on an Android 16 device, for
/// reasons never pinned down, so keep both.
///
/// Widget tests that press back with `handlePopRoute` cannot see any of this:
/// that is the legacy pop channel, where every `PopScope` is consulted. The
/// tests in `branch_back_guard_test.dart` that record
/// `setFrameworkHandlesBack` do cover it.
///
/// Nested routes (item detail, shelf detail) are unaffected: their branch
/// navigator pops them before the guard is reached.
class BranchBackGuard extends StatelessWidget {
  const BranchBackGuard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shell = StatefulNavigationShell.of(context);
    final backBranch = shellIndexToBackBranch(shell.currentIndex);
    return PopScope(
      canPop: backBranch == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || backBranch == null) return;
        shell.goBranch(backBranch);
      },
      child: child,
    );
  }
}

/// Wraps the output of the `StatefulShellRoute` builder so the root
/// navigator tells Android the same thing as the active branch's
/// [BranchBackGuard]: that the framework handles back whenever the branch has
/// somewhere to go back to.
///
/// Its `PopScope` registers on the route that holds the shell, which is what
/// the root navigator consults. The press itself is normally consumed by the
/// branch's guard first; the handler here only runs if it gets this far.
class ShellBackScope extends StatelessWidget {
  const ShellBackScope({
    super.key,
    required this.navigationShell,
    required this.child,
  });

  final StatefulNavigationShell navigationShell;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final backBranch = shellIndexToBackBranch(navigationShell.currentIndex);
    return PopScope(
      canPop: backBranch == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || backBranch == null) return;
        navigationShell.goBranch(backBranch);
      },
      child: child,
    );
  }
}
