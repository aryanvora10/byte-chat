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

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../models/contact.dart';
import '../models/attachment.dart';
import '../models/message.dart';
import '../services/local_db.dart';
import '../services/media/gif_search.dart';
import '../services/media/media_store.dart';
import '../services/media/picture_actions.dart';
import '../services/notification_service.dart';
import '../services/backend/backend.dart';
import '../services/nearby_transport.dart';
import '../services/peer_session.dart';
import '../utils/helpers.dart';
import '../utils/settings.dart';
import '../utils/stickers.dart';
import '../utils/theme.dart';
import '../widgets/pixel/pixel_dialogs.dart';
import '../widgets/pixel/pixel_kit.dart';
import '../widgets/pixel/pixel_sticker.dart';
import '../widgets/contact_picker.dart';
import '../widgets/media_drawer.dart';
import '../widgets/picture_box.dart';
import 'contact_screen.dart';
import 'photo_edit_screen.dart';
import 'media_screen.dart';
import 'picture_screen.dart';
import 'search_screen.dart';
import '../widgets/contact_avatar.dart';
import '../widgets/backdrop.dart' show BackdropCalm;

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.contact, this.highlightId});

  final Contact contact;

  /// A message to jump to and flash on arrival, for search results and
  /// starred messages.
  final String? highlightId;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final _composerFocus = FocusNode();

  List<LocalMessage> _messages = const [];
  StreamSubscription<void>? _dbSub;
  bool _sending = false;
  bool _loadedOnce = false;

  late Contact _contact = widget.contact;

  LocalMessage? _replyingTo;

  final Set<String> _seen = {};

  /// One key per message, so a message can be scrolled to by identity rather
  /// than by a guess at its pixel offset.
  final Map<String, GlobalKey> _keys = {};
  String? _highlighted;
  Timer? _highlightTimer;

  /// Our deletions their phone has not yet confirmed.
  Set<String> _unconfirmedDeletes = const {};

  /// The sticker and GIF drawer, open in place of the keyboard, or null.
  DrawerTab? _drawer;

  bool get _drawerOpen => _drawer != null;
  bool _atBottom = true;

  SessionController? _session;
  bool _warmed = false;

  @override
  void initState() {
    super.initState();
    final db = context.read<LocalDb>();
    _dbSub = db.changes.listen((_) => _load());
    _load();
    // Arriving from a notification can beat the transport opening, so the
    // warm-up is retried when the session reports itself ready rather than
    // being attempted exactly once.
    _session = context.read<SessionController>()..addListener(_warmConnection);
    _warmConnection();
    NotificationService.clearConversation(widget.contact.uid);
    _scroll.addListener(_onScroll);
    // A conversation is for reading: the backdrop holds still and steps back.
    BackdropCalm.enter();
    // The keyboard and the sticker drawer share the same space; whichever
    // the user reaches for last wins it.
    _composerFocus.addListener(() {
      if (_composerFocus.hasFocus && _drawerOpen) {
        setState(() => _drawer = null);
      }
    });
  }

  Future<void> _openPicture(LocalMessage message) async {
    final attachment = message.attachment;
    if (attachment == null || !message.mediaReady) return;
    // A keyboard sticker opens on its own; photos open among their fellows.
    final pictures = attachment.sticker
        ? [message]
        : _messages
              .where(
                (m) =>
                    m.attachment != null &&
                    !m.attachment!.sticker &&
                    m.mediaReady &&
                    !m.deleted,
              )
              .toList();
    final index = pictures.indexWhere((m) => m.id == message.id);
    if (index < 0) return;
    final name = _contact.displayName.isNotEmpty
        ? _contact.displayName
        : '@${_contact.username}';
    final id = await Navigator.of(context).push<String>(
      PixelPageRoute(
        builder: (context) => PictureScreen(
          pictures: pictures,
          initial: index,
          peerName: name,
          onForward: (m) => forwardMessage(context, m),
          onShowInChat: (m) => Navigator.of(context).pop(m.id),
        ),
      ),
    );
    if (id != null && mounted) await _jumpTo(id);
  }

  Future<Uint8List?> _pictureBytes(LocalMessage message) async {
    final attachment = message.attachment;
    if (attachment == null || !message.mediaReady) return null;
    return (await MediaStore.instance).load(message.id, attachment);
  }

  /// Hands a picture to the service and says so if it cannot be sent.
  Future<void> _sendPicture(
    Uint8List raw, {
    bool fromKeyboard = false,
    bool hd = false,
    String caption = '',
  }) async {
    final replyTo = _replyingTo?.id;
    setState(() {
      _replyingTo = null;
      _sending = true;
    });
    try {
      final session = context.read<SessionController>();
      if (!session.isReady) {
        throw StateError('the transport is still starting');
      }
      final sent = await session.messages.sendPicture(
        contact: _contact,
        raw: raw,
        replyTo: replyTo,
        fromKeyboard: fromKeyboard,
        hd: hd,
        caption: caption,
      );
      if (sent == null && mounted) {
        pixelToast(
          context,
          'that is not a picture this can send, or it is over 16 MB',
          danger: true,
        );
      }
    } catch (e) {
      if (mounted) pixelToast(context, 'send failed: $e', danger: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _attach() async {
    final choice = await pixelMenu<String>(
      context,
      items: [
        const PixelMenuItem(
          value: 'gallery',
          label: 'photo',
          icon: 'image',
          detail: 'location and camera details are removed',
        ),
        const PixelMenuItem(value: 'camera', label: 'camera', icon: 'camera'),
        if (GifSearch.available)
          const PixelMenuItem(
            value: 'gif',
            label: 'gif',
            icon: 'gif',
            detail: 'searches go to GIPHY',
          ),
      ],
    );
    if (choice == null || !mounted) return;
    if (choice == 'gif') {
      _openDrawer(DrawerTab.gifs);
      return;
    }

    final List<XFile> files;
    try {
      // No metadata asked for: the picture is rebuilt from its pixels before
      // sending anyway, and asking would need a location permission on some
      // Android versions for data that is then thrown away.
      final picker = ImagePicker();
      if (choice == 'camera') {
        final shot = await picker.pickImage(
          source: ImageSource.camera,
          requestFullMetadata: false,
        );
        files = [?shot];
      } else {
        files = await picker.pickMultiImage(
          limit: 10,
          requestFullMetadata: false,
        );
      }
    } catch (e) {
      if (mounted) pixelToast(context, 'could not open that: $e', danger: true);
      return;
    }
    if (files.isEmpty || !mounted) return;
    final photos = [for (final file in files) await file.readAsBytes()];
    if (!mounted) return;

    final name = _contact.displayName.isNotEmpty
        ? _contact.displayName
        : '@${_contact.username}';
    final result = await Navigator.of(context).push<PhotoEditResult>(
      PixelPageRoute(
        builder: (_) => PhotoEditScreen(photos: photos, recipient: name),
      ),
    );
    if (result == null || !mounted) return;
    for (final photo in result.photos) {
      await _sendPicture(photo.bytes, hd: result.hd, caption: photo.caption);
    }
  }

  void _toggleStickers() {
    if (_drawerOpen) {
      setState(() => _drawer = null);
      return;
    }
    _openDrawer(DrawerTab.stickers);
  }

  void _openDrawer(DrawerTab tab) {
    _composerFocus.unfocus();
    setState(() => _drawer = tab);
    _scrollToBottom(force: true);
  }

  Future<void> _sendGif(GifResult gif) async {
    final Uint8List? bytes;
    try {
      bytes = await GifSearch.download(gif);
    } catch (_) {
      if (mounted) {
        pixelToast(context, 'could not fetch that GIF', danger: true);
      }
      return;
    }
    if (bytes == null) {
      if (mounted) {
        pixelToast(context, 'that GIF is too large to send', danger: true);
      }
      return;
    }
    await _sendPicture(bytes);
  }

  Future<void> _sendSticker(String name) async {
    final replyTo = _replyingTo?.id;
    setState(() => _replyingTo = null);
    try {
      final session = context.read<SessionController>();
      if (!session.isReady) {
        throw StateError('the transport is still starting');
      }
      await session.messages.send(
        contact: _contact,
        body: '',
        sticker: name,
        replyTo: replyTo,
      );
      await AppSettings.noteStickerSent(name);
    } catch (e) {
      if (mounted) pixelToast(context, 'send failed: $e', danger: true);
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final near = _scroll.position.maxScrollExtent - _scroll.offset < 280;
    if (near != _atBottom) setState(() => _atBottom = near);
  }

  /// Opens the peer link as soon as the conversation is on screen.
  ///
  /// `refresh()` first, because arriving here from a notification usually
  /// means the app was away: any backoff recorded before then would otherwise
  /// make the first thing the user sees be a wait.
  void _warmConnection() {
    final controller = _session;
    if (controller == null || !controller.isReady || _warmed) return;
    _warmed = true;
    controller.peers.refresh();
    controller.peers.connect(widget.contact.uid);
    controller.messages.flushOutbox(peerUid: widget.contact.uid, force: true);
  }

  @override
  void dispose() {
    BackdropCalm.leave();
    _highlightTimer?.cancel();
    _session?.removeListener(_warmConnection);
    _dbSub?.cancel();
    _controller.dispose();
    _composerFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // Both read before the first await: after it, the screen may already be
    // on its way out (switching spaces throws the whole tree away), and an
    // element being torn down can still report `mounted` while refusing
    // ancestor lookups.
    final db = context.read<LocalDb>();
    final session = context.read<SessionController>();
    final messages = await db.messagesWith(widget.contact.uid);
    final contact = await db.contact(widget.contact.uid);
    final owed = await db.pendingDeletes(peerUid: widget.contact.uid);
    if (!mounted) return;
    final first = !_loadedOnce;
    _loadedOnce = true;
    final live = {for (final message in messages) message.id};
    _keys.removeWhere((id, _) => !live.contains(id));
    setState(() {
      _messages = messages;
      if (contact != null) _contact = contact;
      _unconfirmedDeletes = (owed[widget.contact.uid] ?? const []).toSet();
    });

    final target = first ? widget.highlightId : null;
    if (target != null) {
      unawaited(_jumpTo(target));
    } else {
      // Only when the reader is already at the live end. Scrolling them back
      // down mid-history because a receipt arrived loses their place.
      _scrollToBottom(force: first);
    }

    if (session.isReady) {
      await session.messages.markRead(widget.contact.uid);
    } else {
      await db.markConversationRead(widget.contact.uid);
    }
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    final replyTo = _replyingTo?.id;
    _controller.clear();
    setState(() {
      _sending = true;
      _replyingTo = null;
    });
    try {
      final session = context.read<SessionController>();
      // `messages` throws while the transport is still opening, which is
      // reachable by typing fast on a screen opened from a notification.
      if (!session.isReady) {
        throw StateError('the transport is still starting');
      }
      await session.messages.send(
        contact: _contact,
        body: text,
        replyTo: replyTo,
      );
    } catch (e) {
      if (mounted) pixelToast(context, 'send failed: $e', danger: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _scrollToBottom({bool force = false}) {
    if (!force && _scroll.hasClients && !_atBottom) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final to = _scroll.position.maxScrollExtent;
      if (force && !_atBottom) {
        _scroll.jumpTo(to);
      } else {
        _scroll.animateTo(
          to,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  /// Scrolls one message into view and flashes it.
  ///
  /// A builder only lays out what is near the viewport, so a message far up
  /// the transcript has no position to scroll to yet. This walks towards it:
  /// guess from its index, let the frame build, and ask again — which
  /// converges in a few hops because each guess lands nearer the target.
  Future<void> _jumpTo(String id, {int attempts = 10}) async {
    final index = _messages.indexWhere((m) => m.id == id);
    if (index < 0) return;

    for (var i = 0; i < attempts; i++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_scroll.hasClients) return;

      final target = _keys[id]?.currentContext;
      if (target != null && target.mounted) {
        await Scrollable.ensureVisible(
          target,
          alignment: 0.3,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
        break;
      }
      final extent = _scroll.position.maxScrollExtent;
      final guess = extent * (index / _messages.length);
      if ((guess - _scroll.offset).abs() < 1) break;
      _scroll.jumpTo(guess.clamp(0.0, extent));
    }

    if (!mounted) return;
    setState(() => _highlighted = id);
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted) setState(() => _highlighted = null);
    });
  }

  Map<String, LocalMessage> get _byId => {
    for (final message in _messages) message.id: message,
  };

  /// Starts a reply and puts the caret where the answer goes.
  ///
  /// Choosing a message to reply to is only half the gesture; without this
  /// the quote appears and the keyboard stays shut, so the next thing the
  /// user has to do is tap the field they were already aiming at.
  void _startReply(LocalMessage message) {
    if (message.deleted) return;
    setState(() => _replyingTo = message);
    _composerFocus.requestFocus();
    // The keyboard and the quote strip both eat height; without this the
    // newest messages end up hidden behind them.
    _scrollToBottom();
  }

  /// The long-press menu on a single message.
  Future<void> _messageMenu(LocalMessage message) async {
    final db = context.read<LocalDb>();

    // A placeholder has no text to copy, star or answer; the only thing left
    // to do with it is clear it away.
    if (message.deleted) {
      final choice = await pixelMenu<String>(
        context,
        items: const [
          PixelMenuItem(
            value: 'remove',
            label: 'remove placeholder',
            icon: 'trash',
            detail: 'from this phone',
          ),
        ],
      );
      if (choice == 'remove') await db.deleteMessage(message.id);
      return;
    }

    final choice = await pixelMenu<String>(
      context,
      items: [
        const PixelMenuItem(value: 'reply', label: 'reply', icon: 'reply'),
        if (message.sticker == null && message.attachment == null)
          const PixelMenuItem(value: 'copy', label: 'copy text', icon: 'copy'),
        PixelMenuItem(
          value: 'star',
          label: message.starred ? 'unstar' : 'star',
          icon: 'star',
        ),
        const PixelMenuItem(value: 'forward', label: 'forward', icon: 'send'),
        if (message.attachment != null && message.mediaReady) ...[
          const PixelMenuItem(
            value: 'save',
            label: 'save to gallery',
            icon: 'arrow_down',
            detail: 'a copy outside ByteChat\'s encryption',
          ),
          const PixelMenuItem(value: 'share', label: 'share', icon: 'reply'),
        ],
        const PixelMenuItem(value: 'info', label: 'details', icon: 'info'),
        if (message.outgoing)
          PixelMenuItem(
            value: 'everyone',
            label: 'delete for everyone',
            icon: 'trash',
            detail: message.status == MessageStatus.pending
                ? 'not sent yet — it never will be'
                : 'asks their phone to remove it',
            danger: true,
          ),
        const PixelMenuItem(
          value: 'delete',
          label: 'delete for me',
          icon: 'trash',
          detail: 'stays on their phone',
          danger: true,
        ),
      ],
    );
    if (choice == null || !mounted) return;

    switch (choice) {
      case 'reply':
        _startReply(message);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: message.body));
        if (mounted) pixelToast(context, 'copied');
      case 'star':
        await db.setStarred(message.id, !message.starred);
        if (mounted) {
          pixelToast(context, message.starred ? 'unstarred' : 'starred');
        }
      case 'info':
        if (mounted) await _showDetails(message);
      case 'delete':
        final sure = await pixelConfirm(
          context,
          title: 'delete message',
          message:
              'Removes it from this phone only. There is no server copy to '
              'delete, and no way to reach into their device — their copy '
              'stays where it is.',
          confirmLabel: 'delete',
          danger: true,
        );
        if (sure) await db.deleteMessage(message.id);
      case 'everyone':
        await _deleteForEveryone(message);
      case 'forward':
        if (mounted) await forwardMessage(context, message);
      case 'save':
        final bytes = await _pictureBytes(message);
        if (bytes == null || !mounted) return;
        final error = await PictureActions.saveToGallery(bytes);
        if (!mounted) return;
        pixelToast(
          context,
          error == null
              ? 'saved to the ByteChat album — that copy is outside the '
                    'encryption'
              : 'could not save: $error',
          danger: error != null,
        );
      case 'share':
        final bytes = await _pictureBytes(message);
        final attachment = message.attachment;
        if (bytes == null || attachment == null) return;
        try {
          await PictureActions.share(
            bytes,
            attachment.mime,
            caption: message.body == attachment.fallbackText
                ? null
                : message.body,
          );
        } catch (e) {
          if (mounted) pixelToast(context, 'could not share: $e', danger: true);
        }
    }
  }

  Future<void> _deleteForEveryone(LocalMessage message) async {
    final unsent = message.status == MessageStatus.pending;
    final sure = await pixelConfirm(
      context,
      title: 'delete for everyone',
      message: unsent
          ? 'This has not left your phone yet. It will be removed and never '
                'sent.'
          : 'Their phone will be asked to remove it, now if you are '
                'connected or the next time you are. Both of you will see '
                'that a message was deleted.\n\n'
                'It cannot be unsent from their memory: if they have read it, '
                'they have read it. And only this app honours the request — '
                'a modified one could keep the copy.',
      confirmLabel: 'delete',
      danger: true,
    );
    if (!sure || !mounted) return;

    final session = context.read<SessionController>();
    if (session.isReady) {
      await session.messages.deleteForEveryone(message);
    } else {
      // Queued in the database either way; the session sends it once it is
      // up, as it does every unconfirmed deletion.
      await context.read<LocalDb>().deleteForEveryone(message);
    }
    if (mounted && unsent) pixelToast(context, 'removed before it was sent');
  }

  Future<void> _showDetails(LocalMessage message) async {
    final text = Theme.of(context).textTheme;
    final route = switch (message.path) {
      DeliveryPath.direct => 'direct link',
      DeliveryPath.bluetooth => 'nearby',
      DeliveryPath.radio => 'radio',
      DeliveryPath.relay => 'relay',
      DeliveryPath.carrier => 'carried by contacts',
      DeliveryPath.server => 'your server (sealed)',
      null => message.outgoing ? 'not sent yet' : 'unknown',
    };
    final status = switch (message.status) {
      MessageStatus.pending => 'waiting to send',
      MessageStatus.sent => 'sent, not yet delivered',
      MessageStatus.delivered => 'delivered',
      MessageStatus.read => 'read',
      MessageStatus.failed => 'failed',
    };

    await pixelDialog<void>(
      context,
      title: 'message details',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _DetailRow(
            label: message.outgoing ? 'sent' : 'they sent',
            value: TimeFmt.fullTime(message.sentAt),
          ),
          if (!message.outgoing && message.receivedAt != null)
            _DetailRow(
              label: 'arrived here',
              value: TimeFmt.fullTime(message.receivedAt!),
            ),
          if (message.outgoing) _DetailRow(label: 'status', value: status),
          if (message.attachment case final att?)
            _DetailRow(
              label: 'picture',
              value:
                  '${att.mime.split('/').last.toUpperCase()} · '
                  '${(att.size / 1024).ceil()} KB'
                  '${att.width != null ? ' · ${att.width}×${att.height}' : ''}',
            ),
          if (message.sticker case final name?)
            _DetailRow(
              label: 'sticker',
              value: Stickers.byName(name)?.label ?? name,
            ),
          _DetailRow(label: 'route', value: route),
          if (message.starred) const _DetailRow(label: 'starred', value: 'yes'),
          const SizedBox(height: 14),
          Text(
            'Timestamps come from the sending device, so a clock that is '
            'wrong there is wrong here too.',
            style: text.bodySmall,
          ),
        ],
      ),
      actions: [
        PixelButton(
          label: 'close',
          kind: PixelButtonKind.ghost,
          compact: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  /// The chat's overflow menu.
  Future<void> _overflow() async {
    final db = context.read<LocalDb>();
    final contact = _contact;
    final choice = await pixelMenu<String>(
      context,
      items: [
        const PixelMenuItem(
          value: 'search',
          label: 'search in chat',
          icon: 'search',
        ),
        PixelMenuItem(
          value: 'mute',
          label: contact.muted ? 'unmute' : 'mute',
          icon: contact.muted ? 'bell' : 'bell_off',
        ),
        const PixelMenuItem(value: 'media', label: 'media', icon: 'image'),
        const PixelMenuItem(value: 'info', label: 'contact info', icon: 'info'),
        const PixelMenuItem(
          value: 'clear',
          label: 'clear this chat',
          icon: 'trash',
          detail: 'wipes the transcript on this phone',
          danger: true,
        ),
      ],
    );
    if (choice == null || !mounted) return;

    switch (choice) {
      case 'search':
        await _searchInChat();
      case 'mute':
        await db.setMuted(contact.uid, !contact.muted);
        if (mounted) {
          pixelToast(
            context,
            contact.muted ? 'notifications on' : 'notifications silenced',
          );
        }
      case 'media':
        await _openMedia();
      case 'info':
        await _openContact();
      case 'clear':
        final sure = await pixelConfirm(
          context,
          title: 'clear chat',
          message:
              'Deletes every message in this conversation from this phone. '
              'Their copy is untouched. This cannot be undone.',
          confirmLabel: 'clear',
          danger: true,
        );
        if (sure) await db.clearMessagesWith(contact.uid);
    }
  }

  Future<void> _searchInChat() async {
    final id = await Navigator.of(context).push<String>(
      PixelPageRoute(builder: (_) => SearchScreen(only: _contact)),
    );
    if (id != null && mounted) await _jumpTo(id);
  }

  Future<void> _openContact() async {
    final id = await Navigator.of(context).push<String>(
      PixelPageRoute(builder: (_) => ContactScreen(contact: _contact)),
    );
    if (id != null && mounted) await _jumpTo(id);
  }

  Future<void> _openMedia() async {
    final id = await Navigator.of(context).push<String>(
      PixelPageRoute(builder: (_) => MediaScreen(contact: _contact)),
    );
    if (id != null && mounted) await _jumpTo(id);
  }

  @override
  Widget build(BuildContext context) {
    final contact = _contact;
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final name = contact.displayName.isNotEmpty
        ? contact.displayName
        : (contact.username.isEmpty ? 'unknown' : '@${contact.username}');
    final handle = contact.username.isEmpty ? '' : '@${contact.username}';

    return PopScope(
      canPop: !_drawerOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _drawerOpen) setState(() => _drawer = null);
      },
      child: _scaffold(context, contact, p, text, name, handle),
    );
  }

  Widget _scaffold(
    BuildContext context,
    Contact contact,
    PixelPalette p,
    TextTheme text,
    String name,
    String handle,
  ) {
    final (
      String trustIcon,
      Color trustColor,
      String trustHint,
    ) = contact.hasKeyConflict
        ? ('warn', p.danger, 'Key changed — review')
        : contact.keyVerified
        ? ('info', p.ok, 'Contact info — key verified')
        : ('info', p.ink, 'Contact info');

    return Scaffold(
      appBar: pixelAppBar(
        context,
        titleWidget: Row(
          children: [
            ContactAvatar(contact: contact, size: 34),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyLarge?.copyWith(color: p.ink),
                  ),
                  _ConnectionLabel(peerUid: contact.uid),
                ],
              ),
            ),
          ],
        ),
        actions: [
          PixelIconButton(
            icon: trustIcon,
            color: trustColor,
            tooltip: trustHint,
            onTap: _openContact,
          ),
          PixelIconButton(icon: 'menu', tooltip: 'Menu', onTap: _overflow),
        ],
      ),
      body: Column(
        children: [
          if (contact.hasKeyConflict)
            _KeyConflictBanner(onReview: _openContact),
          Expanded(
            child: Stack(
              children: [
                _messages.isEmpty
                    ? _EmptyConversation(contact: contact)
                    : ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
                        itemCount: _messages.length,
                        itemBuilder: (context, index) {
                          final message = _messages[index];
                          final fresh = _seen.add(message.id);
                          final previous = index == 0
                              ? null
                              : _messages[index - 1];
                          final box = _MessageBox(
                            key: _keys.putIfAbsent(message.id, GlobalKey.new),
                            message: message,
                            quoted: message.replyTo == null
                                ? null
                                : _byId[message.replyTo],
                            peerHandle: handle,
                            highlighted: _highlighted == message.id,
                            deletePending: _unconfirmedDeletes.contains(
                              message.id,
                            ),
                            onReply: () => _startReply(message),
                            onMenu: () => _messageMenu(message),
                            onJumpToQuote: message.replyTo == null
                                ? null
                                : () => _jumpTo(message.replyTo!),
                            onOpenPicture: _openPicture,
                          );
                          final shown = fresh ? PixelEntrance(child: box) : box;
                          if (previous != null &&
                              TimeFmt.sameDay(
                                previous.orderedAt,
                                message.orderedAt,
                              )) {
                            return shown;
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _DayDivider(day: message.orderedAt),
                              shown,
                            ],
                          );
                        },
                      ),
                if (!_atBottom && _messages.isNotEmpty)
                  Positioned(
                    right: 14,
                    bottom: 12,
                    child: _JumpToLatest(
                      onTap: () => _scrollToBottom(force: true),
                    ),
                  ),
              ],
            ),
          ),
          _Composer(
            controller: _controller,
            focusNode: _composerFocus,
            sending: _sending,
            onSend: _send,
            replyingTo: _replyingTo,
            peerHandle: handle,
            onCancelReply: () => setState(() => _replyingTo = null),
            stickersOpen: _drawerOpen,
            onToggleStickers: _toggleStickers,
            onAttach: _attach,
            onInsertPicture: (raw) => _sendPicture(raw, fromKeyboard: true),
          ),
          if (_drawer case final tab?)
            SafeArea(
              top: false,
              child: MediaDrawer(
                tab: tab,
                onTab: (next) => setState(() => _drawer = next),
                onSticker: _sendSticker,
                onGif: _sendGif,
              ),
            ),
        ],
      ),
    );
  }
}

/// Where one day's messages begin.
/// A rounded style's bubble, with the corner nearest the sender kept
/// tight so the eye can tell whose it is without reading the colour.
BorderRadius _bubbleCorners(double radius, bool mine) {
  final r = Radius.circular(radius);
  final tail = Radius.circular(radius < 3 ? radius : 3);
  return BorderRadius.only(
    topLeft: r,
    topRight: r,
    bottomLeft: mine ? r : tail,
    bottomRight: mine ? tail : r,
  );
}

class _DayDivider extends StatelessWidget {
  const _DayDivider({required this.day});

  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 10),
      child: Row(
        children: [
          Expanded(child: Container(height: 1, color: p.border)),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 10),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: context.shape.corners,
              border: Border.all(color: p.border),
            ),
            child: Text(
              TimeFmt.dayLabel(day).toUpperCase(),
              style: text.labelSmall?.copyWith(color: p.ink),
            ),
          ),
          Expanded(child: Container(height: 1, color: p.border)),
        ],
      ),
    );
  }
}

/// Back to the live end of a conversation after scrolling up through it.
class _JumpToLatest extends StatelessWidget {
  const _JumpToLatest({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: p.surface,
          border: Border.all(color: p.accent, width: AppTheme.hair),
        ),
        child: Center(
          child: PixelIcon('arrow_down', size: 16, color: p.accent),
        ),
      ),
    );
  }
}

class _KeyConflictBanner extends StatelessWidget {
  const _KeyConflictBanner({required this.onReview});

  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(bottom: BorderSide(color: p.danger, width: 1)),
      ),
      child: Row(
        children: [
          PixelIcon('warn', size: 16, color: p.danger),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'KEY CHANGED',
                  style: text.titleSmall?.copyWith(color: p.danger),
                ),
                const SizedBox(height: 3),
                Text('messages are on hold', style: text.bodySmall),
              ],
            ),
          ),
          PixelButton(
            label: 'review',
            kind: PixelButtonKind.danger,
            compact: true,
            expand: false,
            onPressed: onReview,
          ),
        ],
      ),
    );
  }
}

class _ConnectionLabel extends StatefulWidget {
  const _ConnectionLabel({required this.peerUid});
  final String peerUid;

  @override
  State<_ConnectionLabel> createState() => _ConnectionLabelState();
}

class _ConnectionLabelState extends State<_ConnectionLabel> {
  StreamSubscription<({String peerUid, bool connected})>? _sub;
  SessionController? _session;
  ValueNotifier<String>? _radioStatus;
  ValueNotifier<NearbyState>? _nearbyState;
  bool _connected = false;
  bool _preferRadio = false;
  bool _preferBluetooth = false;

  @override
  void initState() {
    super.initState();
    // Opening this screen from a notification can beat the transport being
    // ready. Binding once and giving up left the label reading "connecting"
    // for the life of the screen, even after a channel opened — which is why
    // leaving and coming back appeared to fix it.
    _session = context.read<SessionController>()..addListener(_bind);
    _bind();
    AppSettings.preferRadio().then((value) {
      if (mounted) setState(() => _preferRadio = value);
    });
    AppSettings.preferBluetooth().then((value) {
      if (mounted) setState(() => _preferBluetooth = value);
    });
  }

  void _repaint() {
    if (mounted) setState(() {});
  }

  void _bind() {
    final controller = _session;
    if (_sub != null || controller == null || !controller.isReady) return;

    // Radio sessions come and go without a connection event, so the label
    // follows the transport's status instead.
    _radioStatus = controller.radio.status..addListener(_repaint);
    _nearbyState = controller.nearby.state..addListener(_repaint);

    _sub = controller.peers.connectionEvents
        .where((event) => event.peerUid == widget.peerUid)
        .listen((event) {
          if (mounted) setState(() => _connected = event.connected);
        });

    final open = controller.peers.isConnected(widget.peerUid);
    if (mounted) {
      setState(() => _connected = open);
    } else {
      _connected = open;
    }
  }

  @override
  void dispose() {
    _session?.removeListener(_bind);
    _radioStatus?.removeListener(_repaint);
    _nearbyState?.removeListener(_repaint);
    _sub?.cancel();
    super.dispose();
  }

  Stream<bool>? _live;
  Stream<bool> _liveness(Backend backend) =>
      _live ??= _livenessOf(backend, widget.peerUid).asBroadcastStream();

  Widget _line(BuildContext context, String icon, String label, Color color) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PixelIcon(icon, size: 12, color: color),
          const SizedBox(width: 6),
          // Under the name in the app bar, where width runs short with a
          // long name or large text: shortened, never overflowing.
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final controller = context.read<SessionController>();
    final radio =
        controller.isReady && controller.radio.canReach(widget.peerUid);

    final nearby =
        controller.isReady && controller.nearby.canReach(widget.peerUid);

    // Shown in the order messages will actually be sent.
    if (radio && _preferRadio) {
      return _line(context, 'signal', 'RADIO · VERIFIED', p.accentAlt);
    }
    if (nearby && _preferBluetooth) {
      return _line(context, 'bluetooth', 'BLUETOOTH · ENCRYPTED', p.ok);
    }
    if (_connected) {
      return _line(context, 'lock', 'DIRECT · ENCRYPTED', p.ok);
    }
    if (nearby) {
      return _line(context, 'bluetooth', 'BLUETOOTH · ENCRYPTED', p.ok);
    }

    if (radio) {
      return _line(context, 'signal', 'RADIO · VERIFIED', p.accentAlt);
    }

    final backend = controller.isReady ? controller.backend : null;
    if (backend != null && backend.canDeposit) {
      // A self-hosted server holds the message until they collect it.
      return _line(context, 'lock', 'SERVER · SEALED', p.ok);
    }
    return StreamBuilder<bool>(
      stream: backend == null ? null : _liveness(backend),
      builder: (context, snap) {
        final online = snap.data ?? false;
        return online
            ? _line(context, 'signal', 'ONLINE · CONNECTING', p.warn)
            : _line(context, 'dot', 'OFFLINE · WILL QUEUE', p.inkDim);
      },
    );
  }
}

/// Whether the peer is around: what the backend knows now, then changes.
Stream<bool> _livenessOf(Backend backend, String uid) async* {
  final profile = await backend.profile(uid);
  yield Presence.isLive(
    isOnline: profile?['isOnline'] as bool? ?? false,
    lastSeen: profile?['lastSeen'] as DateTime?,
  );
  yield* backend.watchOnline(uid);
}

class _EmptyConversation extends StatelessWidget {
  const _EmptyConversation({required this.contact});
  final Contact contact;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ContactAvatar(contact: contact, size: 72),
            const SizedBox(height: 18),
            Text(
              contact.displayName.isNotEmpty
                  ? contact.displayName
                  : '@${contact.username}',
              style: text.displaySmall,
            ),
            if (contact.username.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                '@${contact.username}',
                style: text.bodySmall?.copyWith(color: p.accent),
              ),
            ],
            if (contact.about.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                contact.about,
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(color: p.inkDim),
              ),
            ],
            const SizedBox(height: 18),
            Text('NO TRANSCRIPT', style: text.titleSmall),
            const SizedBox(height: 8),
            Text(
              'Messages move device to device and are written only to your '
              'two phones. Nothing is kept anywhere else.',
              textAlign: TextAlign.center,
              style: text.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 108,
            child: Text(label.toUpperCase(), style: text.titleSmall),
          ),
          Expanded(child: Text(value, style: text.bodyMedium)),
        ],
      ),
    );
  }
}

class _MessageBox extends StatelessWidget {
  const _MessageBox({
    super.key,
    required this.message,
    required this.peerHandle,
    required this.onReply,
    required this.onMenu,
    this.onJumpToQuote,
    this.highlighted = false,
    this.deletePending = false,
    this.onOpenPicture,
    this.quoted,
  });

  final LocalMessage message;

  final ValueChanged<LocalMessage>? onOpenPicture;
  final String peerHandle;
  final VoidCallback onReply;
  final VoidCallback onMenu;

  /// Opens the message this one is answering, where it is still here.
  final VoidCallback? onJumpToQuote;

  /// Briefly marked, after being jumped to from search or the starred list.
  final bool highlighted;

  /// Deleted for everyone, and their phone has not confirmed it yet.
  final bool deletePending;

  final LocalMessage? quoted;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final mine = message.outgoing;

    if (message.deleted) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: _SwipeToReply(
          onReply: onReply,
          onMenu: onMenu,
          canReply: false,
          child: _Placeholder(message: message, deletePending: deletePending),
        ),
      );
    }

    // Both kinds of sticker — ours by name, and a keyboard's as a picture —
    // are drawn the same way: no bubble, just the sticker.
    final sticker = message.sticker;
    final Widget? stickerArt = sticker != null
        ? PixelSticker(name: sticker, size: 120)
        : (message.attachment?.sticker ?? false)
        ? PictureBox(
            message: message,
            width: 150,
            sticker: true,
            onOpen: onOpenPicture == null
                ? null
                : (_) => onOpenPicture!(message),
          )
        : null;
    if (stickerArt != null) {
      final align = mine ? CrossAxisAlignment.end : CrossAxisAlignment.start;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: _SwipeToReply(
          onReply: onReply,
          onMenu: onMenu,
          child: Row(
            mainAxisAlignment: mine
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            children: [
              Column(
                crossAxisAlignment: align,
                children: [
                  if (message.replyTo != null) ...[
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: quoted == null ? null : onJumpToQuote,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 220),
                        child: QuoteBlock(
                          quoted: quoted,
                          peerHandle: peerHandle,
                          crossAxisAlignment: align,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  // No bubble: a sticker is the picture, not a message about
                  // one. The frame appears only to mark it when jumped to.
                  DecoratedBox(
                    decoration: BoxDecoration(
                      border: highlighted
                          ? Border.all(color: p.accent, width: AppTheme.frame)
                          : null,
                    ),
                    child: stickerArt,
                  ),
                  const SizedBox(height: 2),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (message.starred) ...[
                        PixelIcon('star', size: 12, color: p.accentAlt),
                        const SizedBox(width: 6),
                      ],
                      _Meta(message: message),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: _SwipeToReply(
        onReply: onReply,
        onMenu: onMenu,
        child: Row(
          mainAxisAlignment: mine
              ? MainAxisAlignment.end
              : MainAxisAlignment.start,
          children: [
            Flexible(
              child: Container(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.of(context).size.width * 0.78,
                ),
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                decoration: BoxDecoration(
                  // A tint, not the button fill: the text on it stays ink.
                  color: highlighted
                      ? Color.alphaBlend(
                          p.accent.withValues(alpha: 0.16),
                          mine ? p.surface : p.surfaceAlt,
                        )
                      : (mine ? p.surface : p.surfaceAlt),
                  borderRadius: _bubbleCorners(context.shape.radius, mine),
                  border: highlighted
                      ? Border.all(color: p.accent, width: AppTheme.frame)
                      : mine
                      ? Border.all(color: p.accent, width: AppTheme.hair)
                      : null,
                ),
                child: Column(
                  crossAxisAlignment: mine
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.start,
                  children: [
                    if (message.replyTo != null) ...[
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: quoted == null ? null : onJumpToQuote,
                        child: QuoteBlock(
                          quoted: quoted,
                          peerHandle: peerHandle,
                          crossAxisAlignment: mine
                              ? CrossAxisAlignment.end
                              : CrossAxisAlignment.start,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (message.attachment != null) ...[
                      PictureBox(
                        message: message,
                        width: (MediaQuery.of(context).size.width * 0.78 - 24)
                            .clamp(120.0, 260.0),
                        onOpen: onOpenPicture == null
                            ? null
                            : (_) => onOpenPicture!(message),
                      ),
                      const SizedBox(height: 6),
                    ],
                    // The text of a picture message is a stand-in for builds
                    // that cannot show it, not a caption.
                    if (message.attachment == null ||
                        message.body != message.attachment!.fallbackText)
                      Text(message.body, style: text.bodyLarge),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (message.starred) ...[
                          PixelIcon('star', size: 12, color: p.accentAlt),
                          const SizedBox(width: 6),
                        ],
                        _Meta(message: message),
                      ],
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

/// Where a deleted message was.
///
/// On our side it also says whether their phone has confirmed the removal,
/// because "deleted for everyone" is a request until it has: a clock while
/// it is queued, a tick once it is done.
class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.message, required this.deletePending});

  final LocalMessage message;
  final bool deletePending;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final mine = message.outgoing;

    return Row(
      mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
      children: [
        Flexible(
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 9, 12, 8),
            decoration: BoxDecoration(
              border: Border.all(color: p.border, width: AppTheme.hair),
            ),
            child: Column(
              crossAxisAlignment: mine
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PixelIcon('trash', size: 12, color: p.inkDim),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        mine
                            ? 'you deleted this message'
                            : 'this message was deleted',
                        style: text.bodyMedium?.copyWith(color: p.inkDim),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      TimeFmt.messageTime(message.sentAt).toUpperCase(),
                      style: text.labelSmall,
                    ),
                    if (mine) ...[
                      const SizedBox(width: 6),
                      deletePending
                          ? PixelIcon('clock', size: 12, color: p.warn)
                          : PixelIcon('check', size: 12, color: p.inkDim),
                      const SizedBox(width: 5),
                      Text(
                        deletePending ? 'NOT YET ON THEIR PHONE' : 'REMOVED',
                        style: text.labelSmall?.copyWith(
                          color: deletePending ? p.warn : p.inkDim,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SwipeToReply extends StatefulWidget {
  const _SwipeToReply({
    required this.child,
    required this.onReply,
    required this.onMenu,
    this.canReply = true,
  });

  final Widget child;

  final VoidCallback onReply;

  /// False for a placeholder: there is nothing left to quote.
  final bool canReply;

  /// Long press opens the action menu. It used to reply, which left no way
  /// to reach copying, starring or deleting, and meant the two gestures on a
  /// message did the same single thing.
  final VoidCallback onMenu;

  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply>
    with SingleTickerProviderStateMixin {
  static const double _maxDrag = 64;
  static const double _commitAt = 44;

  late final AnimationController _springBack =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 160),
      )..addListener(() {
        if (mounted) setState(() {});
      });

  double _dx = 0;
  bool _armed = false;

  @override
  void dispose() {
    _springBack.dispose();
    super.dispose();
  }

  double get _offset => _springBack.isAnimating || _springBack.value > 0
      ? _dx * (1 - _springBack.value)
      : _dx;

  void _start(DragStartDetails _) {
    _springBack.stop();
    _springBack.value = 0;
    _dx = 0;
  }

  void _update(DragUpdateDetails details) {
    setState(() {
      _dx = (_dx + details.delta.dx).clamp(-_maxDrag, 0.0);
      final armed = _dx <= -_commitAt;
      if (armed && !_armed) HapticFeedback.selectionClick();
      _armed = armed;
    });
  }

  void _end(DragEndDetails _) {
    if (_armed) widget.onReply();
    _armed = false;
    _springBack
      ..value = 0
      ..forward();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final offset = _offset.roundToDouble();
    final progress = (-offset / _commitAt).clamp(0.0, 1.0);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: () {
        HapticFeedback.selectionClick();
        widget.onMenu();
      },
      onHorizontalDragStart: widget.canReply ? _start : null,
      onHorizontalDragUpdate: widget.canReply ? _update : null,
      onHorizontalDragEnd: widget.canReply ? _end : null,
      onHorizontalDragCancel: widget.canReply
          ? () => _end(DragEndDetails())
          : null,
      child: Stack(
        alignment: Alignment.centerRight,
        children: [
          if (progress > 0)
            Opacity(
              opacity: progress,
              child: PixelIcon(
                'send',
                size: 16,
                color: progress == 1 ? p.accent : p.inkDim,
              ),
            ),
          Transform.translate(offset: Offset(offset, 0), child: widget.child),
        ],
      ),
    );
  }
}

class QuoteBlock extends StatelessWidget {
  const QuoteBlock({
    super.key,
    required this.quoted,
    required this.peerHandle,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  });

  final LocalMessage? quoted;
  final String peerHandle;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final original = quoted;

    return IntrinsicHeight(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 2, color: p.accentAlt),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: crossAxisAlignment,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  original == null
                      ? 'UNAVAILABLE'
                      : (original.outgoing ? 'YOU' : peerHandle.toUpperCase()),
                  style: text.labelSmall?.copyWith(color: p.accentAlt),
                ),
                const SizedBox(height: 2),
                if (original != null &&
                    original.sticker != null &&
                    !original.deleted)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PixelSticker(
                        name: original.sticker!,
                        size: 28,
                        animate: false,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          Stickers.byName(original.sticker)?.label ?? 'sticker',
                          style: text.bodySmall,
                        ),
                      ),
                    ],
                  )
                else
                  Text(
                    original == null
                        ? 'original message not on this device'
                        : (original.deleted
                              ? 'message deleted'
                              : original.body),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta({required this.message});
  final LocalMessage message;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final time = TimeFmt.messageTime(message.sentAt).toUpperCase();

    if (!message.outgoing) {
      if (!message.isDelayed) return Text(time, style: text.labelSmall);
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PixelIcon('clock', size: 12, color: p.warn),
          const SizedBox(width: 5),
          Text(
            'SENT $time · ARRIVED ${TimeFmt.messageTime(message.orderedAt).toUpperCase()}',
            style: text.labelSmall?.copyWith(color: p.warn),
          ),
        ],
      );
    }

    final transport = switch (message.path) {
      DeliveryPath.relay => ('relay', p.inkDim),
      DeliveryPath.bluetooth => ('bluetooth', p.accentAlt),
      DeliveryPath.radio => ('signal', p.accentAlt),
      DeliveryPath.carrier => ('relay', p.accentAlt),
      DeliveryPath.server => ('relay', p.ok),
      _ => null,
    };

    final Widget state = switch (message.status) {
      MessageStatus.pending => PixelIcon('clock', size: 12, color: p.warn),
      MessageStatus.failed => PixelIcon('warn', size: 12, color: p.danger),
      MessageStatus.sent => _Ticks(count: 1, color: p.inkDim),
      MessageStatus.delivered => _Ticks(count: 2, color: p.inkDim),
      MessageStatus.read => _Ticks(count: 2, color: p.accent),
    };

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(time, style: text.labelSmall),
        if (transport != null) ...[
          const SizedBox(width: 6),
          PixelIcon(transport.$1, size: 12, color: transport.$2),
        ],
        const SizedBox(width: 6),
        state,
      ],
    );
  }
}

class _Ticks extends StatelessWidget {
  const _Ticks({required this.count, required this.color});

  final int count;
  final Color color;

  static const double _size = 12;

  static const double _overlap = 0.95;

  @override
  Widget build(BuildContext context) {
    if (count == 1) return PixelIcon('check', size: _size, color: color);
    return SizedBox(
      width: _size * (1 + _overlap),
      height: _size,
      child: Stack(
        children: [
          PixelIcon('check', size: _size, color: color),
          Positioned(
            left: _size * _overlap,
            child: PixelIcon('check', size: _size, color: color),
          ),
        ],
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.sending,
    required this.onSend,
    required this.peerHandle,
    required this.onCancelReply,
    required this.stickersOpen,
    required this.onToggleStickers,
    required this.onAttach,
    required this.onInsertPicture,
    this.replyingTo,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool stickersOpen;
  final VoidCallback onToggleStickers;
  final VoidCallback onAttach;

  /// A GIF, sticker or image chosen from the keyboard itself — Gboard's own
  /// GIF search, for one — arriving as a file.
  final ValueChanged<Uint8List> onInsertPicture;
  final bool sending;
  final VoidCallback onSend;
  final String peerHandle;
  final VoidCallback onCancelReply;
  final LocalMessage? replyingTo;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;

    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(
          top: BorderSide(color: p.border, width: AppTheme.frame),
        ),
      ),
      child: SafeArea(
        top: false,
        bottom: !stickersOpen,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (replyingTo != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 8, 2),
                child: Row(
                  children: [
                    Expanded(
                      child: QuoteBlock(
                        quoted: replyingTo,
                        peerHandle: peerHandle,
                      ),
                    ),
                    PixelIconButton(
                      icon: 'close',
                      size: 12,
                      color: p.inkDim,
                      tooltip: 'Cancel reply',
                      onTap: onCancelReply,
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  PixelIconButton(
                    icon: 'sticker',
                    color: stickersOpen ? p.accent : p.inkDim,
                    tooltip: stickersOpen ? 'Keyboard' : 'Stickers',
                    onTap: () {
                      if (stickersOpen) {
                        onToggleStickers();
                        focusNode.requestFocus();
                      } else {
                        onToggleStickers();
                      }
                    },
                  ),
                  Expanded(
                    child: TextField(
                      controller: controller,
                      minLines: 1,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      cursorColor: p.accent,
                      cursorWidth: 9,
                      cursorRadius: Radius.zero,
                      style: text.bodyLarge,
                      decoration: InputDecoration(
                        hintText: 'type a message',
                        hintStyle: text.bodyLarge?.copyWith(color: p.inkDim),
                        filled: false,
                        isDense: true,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 10,
                        ),
                      ),
                      onSubmitted: (_) => onSend(),
                      contentInsertionConfiguration:
                          ContentInsertionConfiguration(
                            allowedMimeTypes: Attachment.mimes.toList(),
                            onContentInserted: (content) {
                              final data = content.data;
                              if (data != null && data.isNotEmpty) {
                                onInsertPicture(data);
                              }
                            },
                          ),
                    ),
                  ),
                  PixelIconButton(
                    icon: 'image',
                    color: p.inkDim,
                    tooltip: 'Attach a picture',
                    onTap: sending ? null : onAttach,
                  ),
                  if (sending)
                    const SizedBox(
                      width: 48,
                      child: Center(child: PixelLoader(size: 12)),
                    )
                  else
                    PixelIconButton(
                      icon: 'send',
                      color: p.accent,
                      tooltip: 'Send',
                      onTap: onSend,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
