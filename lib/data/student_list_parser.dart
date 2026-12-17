/// Typed or pasted student names, one per line, in roll order.
///
/// Roll numbers are assigned by the app, so names must not start with a
/// digit: a pasted numbered list ("1. Aditi") is shown as an error for the
/// user to fix, never silently changed.
library;

/// The non-blank lines of [text], with spaces tidied.
List<String> parseStudentNames(String text) => [
      for (final raw in text.split(RegExp(r'\r?\n')))
        if (raw.trim().isNotEmpty) raw.trim().replaceAll(RegExp(r'\s+'), ' '),
    ];

/// The problem with [name] as a student name, or null if it's fine.
String? nameProblem(String name) {
  final n = name.trim();
  if (n.isEmpty) return 'Name is required.';
  if (RegExp(r'^\d').hasMatch(n)) return "A name can't start with a number.";
  return null;
}

/// Problems with a list of names, one message per bad line (empty = fine).
List<String> nameProblems(List<String> names) => [
      for (var i = 0; i < names.length; i++)
        if (RegExp(r'^\d').hasMatch(names[i]))
          'Line ${i + 1} starts with a number. Type names only.',
    ];
