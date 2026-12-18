// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// Responsive layout helpers (APP-7).
//
// The shell already adapts its navigation (a drawer below the breakpoint); the
// pages must reflow too. The layout rules are pure - a width and a text scale
// decide whether a row becomes a column - so the decision is testable without
// a widget tree.

import 'package:flutter/material.dart';

/// The width below which a label/value row stacks instead of sitting side by
/// side.
const double narrowRowBreakpoint = 420;

/// The text scale above which a label/value row stacks: large text needs the
/// room a fixed-width label column would take.
const double largeTextScale = 1.3;

/// Whether a label/value row should stack (label above value) rather than sit
/// in a two-column grid: a narrow viewport or large text.
bool shouldStackRow(double width, double textScale) =>
    width < narrowRowBreakpoint || textScale >= largeTextScale;

/// A label/value row that stacks on a narrow viewport or with large text and
/// sits in two columns otherwise. It never fixes a label column width, so it
/// cannot overflow at small widths.
class AdaptiveInfoRow extends StatelessWidget {
  const AdaptiveInfoRow({
    super.key,
    required this.label,
    required this.value,
    this.labelStyle,
    this.valueStyle,
  });

  final String label;
  final String value;
  final TextStyle? labelStyle;
  final TextStyle? valueStyle;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(1.0);
        final stack = shouldStackRow(constraints.maxWidth, scale);
        final labelWidget = Text(label, style: labelStyle);
        final valueWidget = Text(value, style: valueStyle);
        if (stack) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [labelWidget, valueWidget],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 2, child: labelWidget),
              const SizedBox(width: 8),
              Expanded(flex: 3, child: valueWidget),
            ],
          ),
        );
      },
    );
  }
}

/// A page content wrapper that centres its content and caps it on a wide
/// screen, so a desktop or tablet viewport does not stretch a phone page.
class ResponsivePageWidth extends StatelessWidget {
  const ResponsivePageWidth(
      {super.key, required this.child, this.maxWidth = 840});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}
