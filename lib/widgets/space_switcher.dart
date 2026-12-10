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

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/backend/backend.dart';
import '../services/spaces/spaces.dart';
import '../utils/theme.dart';
import 'pixel/pixel_dialogs.dart';
import 'pixel/pixel_kit.dart';

/// The spaces along the top of the chat list: ByteChat cloud and each
/// server, one tap apart, with a dot where something new arrived.
class SpaceSwitcher extends StatelessWidget {
  const SpaceSwitcher({super.key});

  static Future<void> addSpace(BuildContext context) async {
    final spaces = context.read<Spaces>();
    final choice = await pixelMenu<BackendMode>(
      context,
      title: 'add a space',
      items: [
        const PixelMenuItem(
          value: BackendMode.selfHosted,
          label: 'join a server',
          icon: 'power',
        ),
        if (!spaces.hasCloud)
          const PixelMenuItem(
            value: BackendMode.cloud,
            label: 'ByteChat cloud',
            icon: 'signal',
          ),
      ],
    );
    if (choice != null) await spaces.add(choice);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final spaces = context.watch<Spaces>();
    final active = spaces.active;
    return Container(
      height: 52,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        children: [
          for (final space in spaces.all)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _Chip(
                space: space,
                selected: space.id == active?.id,
                unseen: spaces.unseen(space.id),
                onTap: () {
                  if (space.id == active?.id) return;
                  HapticFeedback.selectionClick();
                  spaces.activate(space.id);
                },
              ),
            ),
          _AddChip(onTap: () => addSpace(context)),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.space,
    required this.selected,
    required this.unseen,
    required this.onTap,
  });

  final Space space;
  final bool selected;
  final bool unseen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final color = selected ? p.ink : p.inkDim;
    return Semantics(
      button: true,
      selected: selected,
      label: '${space.title}${unseen ? ', new messages' : ''}',
      child: InkWell(
        onTap: onTap,
        borderRadius: context.shape.corners,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected ? p.surfaceAlt : p.surface,
            borderRadius: context.shape.corners,
            border: Border.all(color: selected ? p.accent : p.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PixelIcon(
                space.isCloud ? 'signal' : 'power',
                size: 12,
                color: selected ? p.accent : p.inkDim,
              ),
              const SizedBox(width: 8),
              Text(
                space.title.toUpperCase(),
                style: text.labelMedium?.copyWith(color: color),
              ),
              if (unseen) ...[
                const SizedBox(width: 8),
                PixelIcon('dot', size: 12, color: p.accent),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AddChip extends StatelessWidget {
  const _AddChip({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Semantics(
      button: true,
      label: 'Add a space',
      child: InkWell(
        onTap: onTap,
        borderRadius: context.shape.corners,
        child: Container(
          width: 40,
          decoration: BoxDecoration(
            borderRadius: context.shape.corners,
            border: Border.all(color: p.border),
          ),
          child: Center(child: PixelIcon('plus', size: 12, color: p.inkDim)),
        ),
      ),
    );
  }
}
