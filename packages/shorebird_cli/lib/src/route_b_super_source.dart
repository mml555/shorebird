// Route B (selfhost): how a `super.member(...)` site is WRITTEN, decided from
// the SOURCE: with no arguments, with some, or (a getter) with no call at all.
//
// WHY THE SOURCE AND NOT THE KERNEL. TFA specialises a callee for its call
// sites, and when it does it erases the arguments from the AOT kernel. Measured
// on a permanent control (`selfhost/engine/route_b/super0/s2b0/`):
//
//     source        super.tag('a', 7)      two arguments
//     import kernel tag(String a, int b)   call site passes two
//     AOT kernel    tag()                  call site passes ZERO
//
// The analyzer reads the AOT kernel. So an admission gate that asks the AOT
// kernel how many arguments a super call has would ADMIT `super.tag('a', 7)`
// as a zero-argument call, and the replacement would then be compiled from
// source against the import kernel, where the member takes two parameters.
//
// The division of authority this file exists to enforce:
//
//     AOT kernel     a genuine super operation exists here, and what it retains
//     PATCH SOURCE   what the developer actually wrote  <-- this file
//     import kernel  what that super means locally, decided by dart2bytecode
//
// FAIL-CLOSED. Three outcomes, and only one of them admits. Anything this
// scanner cannot read confidently is [RouteBSuperArgs.unverifiable], never
// "probably fine": a wrong answer here compiles and then misbehaves on a
// device, which is the failure mode the whole project is organised against.
/// What the SOURCE says about a `super.member(...)` call's argument list.
enum RouteBSuperArgs {
  /// `super.member()` — an empty argument list, containing only trivia.
  zeroArguments,

  /// Something is between the parentheses, or type arguments are present.
  hasArguments,

  /// The scanner could not establish either answer: the offset does not name
  /// the member, no `super.` prefix precedes it, the parentheses are missing or
  /// unbalanced. Refused, not guessed.
  unverifiable,
}

/// The exact source span of a `super.member()` call, for the producer to
/// replace with a compiler intrinsic.
///
/// [start] is the `super` keyword; [end] is one past the closing paren, so
/// `source.substring(start, end)` is the whole call and nothing else.
class RouteBSuperCallSpan {
  /// {@macro route_b_super_call_span}
  const RouteBSuperCallSpan({
    required this.start,
    required this.end,
    this.open,
  });

  /// Offset of the `super` keyword.
  final int start;

  /// Offset of the `(` of a call written with arguments, or null.
  final int? open;

  /// One past the closing `)`.
  final int end;
}

/// The span of the zero-argument `super.[member]()` call at [offset], or null
/// when [routeBSuperCallArgs] would not admit it.
///
/// One reader for both answers, so the producer cannot admit a call on one
/// scan and then replace a span computed by another.
RouteBSuperCallSpan? routeBSuperCallSpan({
  required String source,
  required int offset,
  required String member,
}) {
  final result = _read(source: source, offset: offset, member: member);
  return result.args == RouteBSuperArgs.zeroArguments ? result.span : null;
}

/// The span of the `super.[member](a, b)` call at [offset], with its
/// parentheses, or null when it is not one, has type arguments, or its closing
/// `)` cannot be found.
RouteBSuperCallSpan? routeBSuperCallWithArgumentsSpan({
  required String source,
  required int offset,
  required String member,
}) {
  final result = _read(source: source, offset: offset, member: member);
  return result.args == RouteBSuperArgs.hasArguments ? result.span : null;
}

/// The span of `super.[member]` at [offset] read as a getter: whatever follows
/// it stays. Null when the source is not written that way.
RouteBSuperCallSpan? routeBSuperGetterSpan({
  required String source,
  required int offset,
  required String member,
}) {
  final start = _superPrefix(source, offset, member);
  return start == null
      ? null
      : RouteBSuperCallSpan(start: start, end: offset + member.length);
}

/// Reads the `super.[member](…)` call at [offset] in [source].
///
/// [offset] is the Kernel `SuperMethodInvocation.fileOffset`, which points at
/// the MEMBER NAME rather than at `super` — measured on both kernels of the
/// control specimen, where it is 1066 in each, so it is also stable across the
/// AOT boundary.
RouteBSuperArgs routeBSuperCallArgs({
  required String source,
  required int offset,
  required String member,
}) => _read(source: source, offset: offset, member: member).args;

class _Read {
  const _Read(this.args, [this.span]);
  final RouteBSuperArgs args;
  final RouteBSuperCallSpan? span;
}

/// Where the `super` of `super.[member]` starts, when [offset] names [member]
/// and that is what precedes it.
int? _superPrefix(String source, int offset, String member) {
  if (offset < 0 || offset + member.length > source.length) return null;
  // The offset must actually name the member. If it does not, the analyzer and
  // this scanner disagree about where the site is, and nothing below can be
  // trusted.
  if (!source.startsWith(member, offset)) return null;
  // An identifier character immediately before or after would mean the offset
  // landed inside a longer name (`tagged` when looking for `tag`).
  if (_isIdentifierPart(_charAt(source, offset - 1)) ||
      _isIdentifierPart(_charAt(source, offset + member.length))) {
    return null;
  }

  // Confirm the prefix really is `super` `.` — the producer refuses unusual
  // `this` spacing for the same reason, and this is the same class of guess.
  var i = _skipTriviaBackward(source, offset - 1);
  if (_charAt(source, i) != '.') return null;
  i = _skipTriviaBackward(source, i - 1);
  const keyword = 'super';
  final start = i - keyword.length + 1;
  if (start < 0 || !source.startsWith(keyword, start)) return null;
  return _isIdentifierPart(_charAt(source, start - 1)) ? null : start;
}

_Read _read({
  required String source,
  required int offset,
  required String member,
}) {
  final start = _superPrefix(source, offset, member);
  if (start == null) return const _Read(RouteBSuperArgs.unverifiable);

  // Forward to the argument list.
  var j = _skipTriviaForward(source, offset + member.length);
  if (j >= source.length) return const _Read(RouteBSuperArgs.unverifiable);
  // `super.foo<T>()` is a generic invocation and stays refused. Reported as
  // hasArguments rather than unverifiable: it IS readable, and it is exactly a
  // shape v1 declines.
  if (source[j] == '<') return const _Read(RouteBSuperArgs.hasArguments);
  if (source[j] != '(') return const _Read(RouteBSuperArgs.unverifiable);

  // The first thing that is not trivia or `)` means arguments are present.
  final open = j;
  j = _skipTriviaForward(source, j + 1);
  if (j >= source.length) return const _Read(RouteBSuperArgs.unverifiable);
  if (source[j] != ')') {
    final close = _closing(source, open);
    return _Read(
      RouteBSuperArgs.hasArguments,
      close == null
          ? null
          : RouteBSuperCallSpan(start: start, end: close + 1, open: open),
    );
  }
  return _Read(
    RouteBSuperArgs.zeroArguments,
    RouteBSuperCallSpan(start: start, end: j + 1),
  );
}

/// The bracket closing the one at [open], past nested brackets, comments and
/// strings (with their interpolations), or null.
int? _closing(String s, int open) {
  final closers = <String>[];
  var i = open;
  while (i < s.length) {
    final skipped = _skipTriviaForward(s, i);
    if (skipped != i) {
      i = skipped;
      continue;
    }
    final c = s[i];
    if (c == "'" || c == '"') {
      final raw =
          _charAt(s, i - 1) == 'r' && !_isIdentifierPart(_charAt(s, i - 2));
      final end = _stringEnd(s, i, raw: raw);
      if (end == null) return null;
      i = end;
      continue;
    }
    if (c == '(') closers.add(')');
    if (c == '[') closers.add(']');
    if (c == '{') closers.add('}');
    if (c == ')' || c == ']' || c == '}') {
      if (closers.isEmpty || closers.removeLast() != c) return null;
      if (closers.isEmpty) return i;
    }
    i++;
  }
  return null;
}

/// One past the string literal starting with the quote at [from], or null.
int? _stringEnd(String s, int from, {required bool raw}) {
  final quote = s.startsWith(s[from] * 3, from) ? s[from] * 3 : s[from];
  var i = from + quote.length;
  while (i < s.length) {
    if (s.startsWith(quote, i)) return i + quote.length;
    if (!raw && s[i] == r'\') {
      i += 2;
    } else if (!raw && s.startsWith(r'${', i)) {
      final close = _closing(s, i + 1);
      if (close == null) return null;
      i = close + 1;
    } else {
      i++;
    }
  }
  return null;
}

String? _charAt(String s, int i) => (i < 0 || i >= s.length) ? null : s[i];

bool _isIdentifierPart(String? c) =>
    c != null &&
    (c == '_' ||
        c == r'$' ||
        (c.codeUnitAt(0) >= 0x30 && c.codeUnitAt(0) <= 0x39) ||
        (c.codeUnitAt(0) >= 0x41 && c.codeUnitAt(0) <= 0x5A) ||
        (c.codeUnitAt(0) >= 0x61 && c.codeUnitAt(0) <= 0x7A));

bool _isSpace(String c) =>
    c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f';

/// Forward past whitespace, `//` comments and nested `/* */` comments.
int _skipTriviaForward(String s, int from) {
  var i = from;
  while (i < s.length) {
    if (_isSpace(s[i])) {
      i++;
      continue;
    }
    if (s.startsWith('//', i)) {
      while (i < s.length && s[i] != '\n') {
        i++;
      }
      continue;
    }
    if (s.startsWith('/*', i)) {
      // Dart block comments nest, so a depth count is not paranoia.
      var depth = 1;
      i += 2;
      while (i < s.length && depth > 0) {
        if (s.startsWith('/*', i)) {
          depth++;
          i += 2;
        } else if (s.startsWith('*/', i)) {
          depth--;
          i += 2;
        } else {
          i++;
        }
      }
      continue;
    }
    return i;
  }
  return i;
}

/// Backward past whitespace only.
///
/// NOT past comments. Scanning comments in reverse cannot be done correctly
/// without lexing the whole file forward — `*/` may sit inside a string — and a
/// comment between `super` and `.` is rare enough that refusing it as
/// [RouteBSuperArgs.unverifiable] costs nothing. Under-reading here is safe;
/// over-reading is not.
int _skipTriviaBackward(String s, int from) {
  var i = from;
  while (i >= 0 && _isSpace(s[i])) {
    i--;
  }
  return i;
}
