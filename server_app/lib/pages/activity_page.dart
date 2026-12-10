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

import '../server_controller.dart';
import '../shell.dart';

class ActivityPage extends StatelessWidget {
  const ActivityPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final events = context
        .watch<ServerController>()
        .server
        .recent
        .reversed
        .toList();
    String time(DateTime t) =>
        '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}:'
        '${t.second.toString().padLeft(2, '0')}';

    return ServerPage(
      title: 'activity',
      children: [
        Text(
          'Who joined, what changed, where the server can be reached. Never '
          'what anyone said: the server cannot read it.',
          style: text.bodySmall,
        ),
        const SizedBox(height: 12),
        if (events.isEmpty) Text('Nothing yet.', style: text.bodyMedium),
        for (final e in events)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: p.border)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 74,
                  child: Text(time(e.at), style: text.labelSmall),
                ),
                SizedBox(width: 84, child: PixelTag(e.kind)),
                Expanded(child: Text(e.text, style: text.bodyMedium)),
              ],
            ),
          ),
      ],
    );
  }
}
