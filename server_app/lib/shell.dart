//    ByteChat
//    Copyright (C) 2026 Saurabh Kumar Yadav
//
//    This program is free software: you can redistribute it and/or modify
//    it under the terms of the GNU General Public License as published by
//    the Free Software Foundation, either version 3 of the License, or
//    (at your option) any later version.
//
//    This program is distributed in the hope that it will be useful,
//    but WITHOUT ANY WARRANTY; without even the implied warranty of
//    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//    GNU General Public License for more details.
//
//    You should have received a copy of the GNU General Public License
//    along with this program.  If not, see <https://www.gnu.org/licenses/>.

import 'package:bytechat_ui/bytechat_ui.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'pages/activity_page.dart';
import 'pages/invites_page.dart';
import 'pages/members_page.dart';
import 'pages/network_page.dart';
import 'pages/overview_page.dart';
import 'server_controller.dart';

class _Section {
  const _Section(this.label, this.icon, this.build);

  final String label;
  final String icon;
  final Widget Function() build;
}

final List<_Section> _sections = [
  _Section('overview', 'signal', () => const OverviewPage()),
  _Section('members', 'user', () => const MembersPage()),
  _Section('invites', 'user_plus', () => const InvitesPage()),
  _Section('network', 'relay', () => const NetworkPage()),
  _Section('activity', 'clock', () => const ActivityPage()),
  _Section('appearance', 'eye', () => const AppearanceScreen()),
];

/// Desktop first: a sidebar and a wide content area. On a phone the same
/// sections sit along the bottom.
class ServerShell extends StatefulWidget {
  const ServerShell({super.key});

  static const double wide = 840;

  @override
  State<ServerShell> createState() => _ServerShellState();
}

class _ServerShellState extends State<ServerShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final width = MediaQuery.sizeOf(context).width;
    final page = KeyedSubtree(
      key: ValueKey(_index),
      child: _sections[_index].build(),
    );

    if (width >= ServerShell.wide) {
      return Scaffold(
        body: Row(
          children: [
            _Sidebar(
              index: _index,
              onSelect: (i) => setState(() => _index = i),
            ),
            Container(width: 1, color: p.border),
            Expanded(child: page),
          ],
        ),
      );
    }
    return Scaffold(
      body: page,
      bottomNavigationBar: _BottomBar(
        index: _index,
        onSelect: (i) => setState(() => _index = i),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final controller = context.watch<ServerController>();
    return Container(
      width: 232,
      color: p.surface,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 4),
              child: Text('BYTECHAT', style: text.displaySmall),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Text('SERVER', style: text.labelMedium),
            ),
            for (var i = 0; i < _sections.length; i++)
              _NavItem(
                section: _sections[i],
                selected: i == index,
                onTap: () => onSelect(i),
              ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.all(16),
              child: PixelCard(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    PixelIcon(
                      'dot',
                      size: 12,
                      color: controller.running ? p.ok : p.danger,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        controller.running
                            ? 'Running · ${controller.server.onlineUids.length} online'
                            : 'Stopped',
                        style: text.labelMedium?.copyWith(color: p.ink),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.section,
    required this.selected,
    required this.onTap,
  });

  final _Section section;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final color = selected ? p.accent : p.inkDim;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            color: selected ? p.surfaceAlt : null,
            borderRadius: context.shape.corners,
            border: selected ? Border.all(color: p.border) : null,
          ),
          child: Row(
            children: [
              PixelIcon(section.icon, size: 16, color: color),
              const SizedBox(width: 12),
              Text(
                section.label.toUpperCase(),
                style: text.labelLarge?.copyWith(
                  color: selected ? p.ink : p.inkDim,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.border)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            for (var i = 0; i < _sections.length; i++)
              Expanded(
                child: InkWell(
                  onTap: () => onSelect(i),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        PixelIcon(
                          _sections[i].icon,
                          size: 16,
                          color: i == index ? p.accent : p.inkDim,
                        ),
                        const SizedBox(height: 4),
                        // The label size used everywhere else, shrunk only
                        // if a long one would not fit a narrow phone.
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            _sections[i].label,
                            maxLines: 1,
                            style: text.labelSmall?.copyWith(
                              color: i == index ? p.ink : p.inkDim,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A page in the content area: a title bar, then content no wider than
/// reads well on a big monitor.
class ServerPage extends StatelessWidget {
  const ServerPage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const [],
  });

  final String title;
  final List<Widget> children;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: pixelAppBar(
        context,
        title: title,
        showBack: false,
        actions: actions,
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: children,
          ),
        ),
      ),
    );
  }
}

/// Lays cards out in columns on wide screens, stacked on narrow ones.
class Columns extends StatelessWidget {
  const Columns({super.key, required this.children, this.minWidth = 320});

  final List<Widget> children;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = (constraints.maxWidth / minWidth).floor().clamp(
          1,
          children.length,
        );
        final width = (constraints.maxWidth - 16 * (count - 1)) / count;
        return Wrap(
          spacing: 16,
          runSpacing: 16,
          children: [
            for (final child in children) SizedBox(width: width, child: child),
          ],
        );
      },
    );
  }
}

String ago(DateTime? at) {
  if (at == null) return 'never';
  final d = DateTime.now().difference(at);
  if (d.inSeconds < 60) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

String bytes(int n) {
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
  return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
}
