import 'package:flutter/material.dart';

import '../core/theme.dart';

/// A friendly empty state inside a scrollable, so pull-to-refresh still works.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.message});

  final IconData icon;
  final String title;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
      const SizedBox(height: 96),
      Icon(icon, size: 56, color: t.colorScheme.outline),
      const SizedBox(height: 12),
      Text(title, textAlign: TextAlign.center, style: t.textTheme.titleMedium),
      if (message != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 8, 32, 0),
          child: Text(message!, textAlign: TextAlign.center, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.outline)),
        ),
    ]);
  }
}

/// A white rounded card used across the app.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.onTap, this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 12)});

  final Widget child;
  final EdgeInsets padding;
  final EdgeInsets margin;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: margin,
      child: Material(
        color: t.colorScheme.surfaceContainerLowest,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radius),
          side: BorderSide(color: t.colorScheme.outlineVariant.withValues(alpha: 0.35)),
        ),
        child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
      child: Row(children: [
        Expanded(child: Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600))),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

/// A small coloured label: "Published", "Paid", "A" ...
class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Text(text, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

class StatusPill extends StatelessWidget {
  const StatusPill(this.status, {super.key, this.label});

  final String status;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final text = label ?? (status.isEmpty ? '' : status[0].toUpperCase() + status.substring(1).replaceAll('_', ' '));
    return Pill(text, color: statusColor(context, status));
  }
}

class KeyValue extends StatelessWidget {
  const KeyValue(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 2, child: Text(label, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.outline))),
        Expanded(flex: 3, child: Text(value, textAlign: TextAlign.right, style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500))),
      ]),
    );
  }
}

void showSnack(BuildContext context, String message, {bool error = false}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      behavior: SnackBarBehavior.floating,
      backgroundColor: error ? const Color(0xFF3A3A3A) : null,
    ));
}

/// A rounded, tinted square holding an icon: used on feature tiles and list rows.
class IconBadge extends StatelessWidget {
  const IconBadge(this.icon, {super.key, this.color, this.size = 44});

  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: c.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(size * 0.32)),
      child: Icon(icon, color: c, size: size * 0.52),
    );
  }
}

/// A card that opens a feature: icon, title and a line about it.
class FeatureTile extends StatelessWidget {
  const FeatureTile({super.key, required this.icon, required this.title, this.subtitle, this.color, this.onTap, this.trailing});

  final IconData icon;
  final String title;
  final String? subtitle;
  final Color? color;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Panel(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Row(children: [
        IconBadge(icon, color: color),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
            if (subtitle != null) Text(subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.outline)),
          ]),
        ),
        trailing ?? Icon(Icons.chevron_right_rounded, color: t.colorScheme.outline),
      ]),
    );
  }
}

/// A coloured note across the width: tips, warnings, privacy notes.
class InfoBanner extends StatelessWidget {
  const InfoBanner(this.text, {super.key, this.icon = Icons.info_outline_rounded, this.color, this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 12), this.action});

  final String text;
  final IconData icon;
  final Color? color;
  final EdgeInsets margin;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = color ?? t.colorScheme.onSurface;
    return Container(
      margin: margin,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(14), border: Border.all(color: c.withValues(alpha: 0.25))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: c, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurface, height: 1.4))),
        if (action != null) action!,
      ]),
    );
  }
}

/// A figure in a ring, e.g. a quiz score or how much of today's plan is done.
class ScoreRing extends StatelessWidget {
  const ScoreRing({super.key, required this.value, required this.label, this.size = 64, this.color});

  /// 0 .. 1
  final double value;
  final String label;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(alignment: Alignment.center, children: [
        SizedBox.expand(child: CircularProgressIndicator(value: value.clamp(0.0, 1.0), strokeWidth: size / 10, color: c, backgroundColor: c.withValues(alpha: 0.14))),
        Text(label, style: TextStyle(fontWeight: FontWeight.w700, fontSize: size / 4.2, color: c)),
      ]),
    );
  }
}

/// Ask a yes / no question; true when confirmed.
Future<bool> confirm(BuildContext context, String title, String message, {String yes = 'Yes', String no = 'Cancel', bool danger = false}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(no)),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.onSurface, foregroundColor: Theme.of(context).colorScheme.surface) : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(yes),
        ),
      ],
    ),
  );
  return ok == true;
}
