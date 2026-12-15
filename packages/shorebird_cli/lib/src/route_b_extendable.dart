// The entries are library URIs, which cannot wrap.
// ignore_for_file: lines_longer_than_80_chars

/// The framework classes a release is built to take new kinds of, as the
/// interface generator's `--extendable-if-used` spells them.
///
/// A patch may add a class over one of these. Over any other release class it is
/// refused, because the release's code was compiled knowing every kind of it
/// there is. Only classes the app uses are granted, so a list entry costs
/// nothing in an app without it. The cost of the ones every app has was measured
/// on a small app; see `selfhost/ROUTE_B.md`, "Adding a class".
const routeBExtendableClasses = <String>[
  'package:flutter/src/widgets/framework.dart#StatelessWidget',
  'package:flutter/src/widgets/framework.dart#StatefulWidget',
  'package:flutter/src/widgets/framework.dart#State',
  'package:flutter/src/widgets/framework.dart#InheritedWidget',
  'package:flutter/src/widgets/ticker_provider.dart#SingleTickerProviderStateMixin',
  'package:flutter/src/widgets/ticker_provider.dart#TickerProviderStateMixin',
  'package:flutter/src/widgets/automatic_keep_alive.dart#AutomaticKeepAliveClientMixin',
  'package:flutter/src/widgets/binding.dart#WidgetsBindingObserver',
  'package:flutter/src/widgets/preferred_size.dart#PreferredSizeWidget',
  'package:flutter/src/widgets/inherited_notifier.dart#InheritedNotifier',
  'package:flutter/src/widgets/sliver_persistent_header.dart#SliverPersistentHeaderDelegate',
  // Flutter exports this one; since 3.50 it is declared in its own package.
  'package:listen/src/listen.dart#ChangeNotifier',
  'package:flutter/src/rendering/custom_paint.dart#CustomPainter',
  'package:flutter/src/rendering/proxy_box.dart#CustomClipper',
];
