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
import 'dart:ui';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'screens/server/mode_choice_screen.dart';
import 'screens/server/server_join_screen.dart';
import 'screens/server/server_pending_screen.dart';
import 'services/media/media_store.dart';
import 'services/spaces/space_watchers.dart';
import 'services/spaces/spaces.dart';
import 'services/backend/firebase_backend.dart';
import 'services/server/server_services.dart';
import 'services/server/server_backend.dart';
import 'services/server/server_session.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

import 'firebase_options.dart';
import 'models/user_model.dart';
import 'screens/auth_screen.dart';
import 'screens/chat_screen.dart';
import 'screens/connecting_screen.dart';
import 'screens/home_screen.dart';
import 'screens/username_setup_screen.dart';
import 'services/auth_service.dart';
import 'services/background_service.dart';
import 'services/crypto_service.dart';
import 'services/local_db.dart';
import 'services/message_service.dart';
import 'services/notification_service.dart';
import 'services/peer_session.dart';
import 'services/signaling_service.dart';
import 'services/theme_controller.dart';
import 'services/user_service.dart';
import 'utils/settings.dart';
import 'utils/theme.dart';
import 'widgets/pixel/pixel_kit.dart';
import 'utils/font_licenses.dart';
import 'widgets/backdrop.dart';

@pragma('vm:entry-point')
Future<void> _onBackgroundPush(RemoteMessage message) async {
  final data = message.data;
  final type = data['type'];

  final port = IsolateNameServer.lookupPortByName(MessageService.wakePortName);
  port?.send([type, data['peerUid']]);

  if (type == 'message_waiting') {
    await NotificationService.showFromPush(data);
  }
}

/// The navigator of the space in use. Each space has its own app, and so
/// its own navigator.
GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FontLicenses.register();
  BackgroundService.configure();
  await NotificationService.init();
  final spaces = await Spaces.load();
  NotificationService.onOpenSpace = spaces.activate;
  // Joined servers whose space is not open still notify.
  SpaceWatchers(spaces);
  // Firebase is started only for a ByteChat cloud space, and only once one
  // is opened. With self-hosted spaces alone it is never initialised.
  if (spaces.active?.isCloud ?? false) await startFirebase();
  runApp(ByteChatApp(spaces: spaces));
}

bool _firebaseStarted = false;

/// Brings up Firebase, for ByteChat cloud only.
Future<void> startFirebase() async {
  if (_firebaseStarted) return;
  _firebaseStarted = true;
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  FirebaseMessaging.onBackgroundMessage(_onBackgroundPush);
  // Automatic token fetching is off in the manifest, so an install with
  // only self-hosted spaces never registers with Firebase.
  await FirebaseMessaging.instance.setAutoInitEnabled(true);
  await FirebaseMessaging.instance.setForegroundNotificationPresentationOptions(
    alert: false,
    badge: true,
    sound: false,
  );
}

/// Leaving the cloud space: close Firestore's connection now rather than
/// leave it idle while another space is in use.
Future<void> _quietFirebase() async {
  if (!_firebaseStarted) return;
  try {
    await FirebaseFirestore.instance.terminate();
  } catch (_) {}
}

class ByteChatApp extends StatelessWidget {
  const ByteChatApp({super.key, required this.spaces});

  final Spaces spaces;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => ThemeController()),
        ChangeNotifierProvider.value(value: spaces),
      ],
      child: Consumer<Spaces>(
        builder: (context, spaces, _) {
          final space = spaces.active;
          if (space == null) {
            return const _Themed(home: ModeChoiceScreen());
          }
          // Keyed by space: switching throws the whole previous space away
          // — its services, connections and screens — and builds the next.
          return SpaceScope(key: ValueKey(space.id), space: space);
        },
      ),
    );
  }
}

/// The app itself, in the chosen look.
class _Themed extends StatelessWidget {
  const _Themed({required this.home, this.navigator});

  final Widget home;
  final GlobalKey<NavigatorState>? navigator;

  @override
  Widget build(BuildContext context) {
    final themes = context.watch<ThemeController>();
    final theme = AppTheme.build(themes.look);
    currentStyleMotion = themes.look.style.motion;
    return MaterialApp(
      title: 'ByteChat',
      navigatorKey: navigator,
      debugShowCheckedModeBanner: false,
      theme: theme,
      darkTheme: theme,
      themeMode: themes.look.palette.isLight ? ThemeMode.light : ThemeMode.dark,
      // The backdrop sits under the navigator, so it is drawn once for the
      // whole app rather than once per screen.
      builder: (context, child) =>
          BackdropLayer(child: child ?? const SizedBox.shrink()),
      home: home,
    );
  }
}

/// One space: its own identity, database, pictures and services, and its
/// own app on top. The services sit *above* the app, so every screen
/// pushed onto its navigator can reach them.
class SpaceScope extends StatefulWidget {
  const SpaceScope({super.key, required this.space});

  final Space space;

  @override
  State<SpaceScope> createState() => _SpaceScopeState();
}

class _SpaceScopeState extends State<SpaceScope> {
  final GlobalKey<NavigatorState> _navigator = GlobalKey<NavigatorState>();
  late final Future<void> _ready;

  @override
  void initState() {
    super.initState();
    final space = widget.space;
    AppSettings.scope = space.prefsScope;
    MediaStore.folder = space.mediaFolder;
    NotificationService.space = space.id;
    navigatorKey = _navigator;
    _ready = space.isCloud ? startFirebase() : Future.value();
  }

  @override
  void dispose() {
    if (widget.space.isCloud) unawaited(_quietFirebase());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final space = widget.space;
    return FutureBuilder<void>(
      future: _ready,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const _Themed(home: PixelLoadingView(label: 'opening'));
        }
        return MultiProvider(
          providers: [
            Provider(create: (_) => CryptoService(keyEntry: space.keyEntry)),
            Provider(
              create: (_) => LocalDb(fileName: space.dbFile),
              dispose: (_, db) => db.close(),
            ),
            if (space.isCloud) ..._cloudProviders() else ..._selfHosted(space),
          ],
          child: _Themed(
            navigator: _navigator,
            home: space.isCloud ? const AuthGate() : const SelfHostedGate(),
          ),
        );
      },
    );
  }

  List<SingleChildWidget> _cloudProviders() => [
    ChangeNotifierProvider<AuthService>(create: (_) => FirebaseAuthService()),
    Provider<UserService>(create: (_) => FirebaseUserService()),
    Provider<SignalingService>(create: (_) => FirebaseSignalingService()),
    ChangeNotifierProvider(
      create: (context) => SessionController(
        db: context.read<LocalDb>(),
        crypto: context.read<CryptoService>(),
        signaling: context.read<SignalingService>(),
        createBackend: (uid) => FirebaseBackend(
          selfUid: uid,
          crypto: context.read<CryptoService>(),
          db: context.read<LocalDb>(),
        ),
      ),
    ),
  ];

  List<SingleChildWidget> _selfHosted(Space space) => [
    ChangeNotifierProvider(
      create: (context) => ServerSession(
        context.read<CryptoService>(),
        scope: space.prefsScope,
        // A space is called by its server's name unless renamed.
        onServerNamed: (name) {
          final spaces = context.read<Spaces>();
          final now = spaces.all.where((s) => s.id == space.id).firstOrNull;
          if (now != null && now.label.isEmpty) {
            unawaited(spaces.rename(space.id, name));
          }
        },
      )..load(),
    ),
    ChangeNotifierProvider<AuthService>(
      create: (context) => ServerAuthService(context.read<ServerSession>()),
    ),
    Provider<UserService>(
      create: (context) => ServerUserService(context.read<ServerSession>()),
    ),
    Provider<SignalingService>(
      create: (context) =>
          ServerSignalingService(context.read<ServerSession>()),
    ),
    ChangeNotifierProvider(
      create: (context) => SessionController(
        db: context.read<LocalDb>(),
        crypto: context.read<CryptoService>(),
        signaling: context.read<SignalingService>(),
        createBackend: (uid) => ServerBackend(
          session: context.read<ServerSession>(),
          selfUid: uid,
          crypto: context.read<CryptoService>(),
          db: context.read<LocalDb>(),
        ),
      ),
    ),
  ];
}

/// On a self-hosted server: choose and join one, wait to be let in, then
/// the app. Membership and profile are kept on the phone, so once joined
/// the app opens with or without the server.
class SelfHostedGate extends StatelessWidget {
  const SelfHostedGate({super.key});

  @override
  Widget build(BuildContext context) {
    final session = context.watch<ServerSession>();
    if (!session.loaded) {
      return const PixelLoadingView(label: 'opening');
    }
    if (session.server == null || session.membership == 'none') {
      return const ServerJoinScreen();
    }
    if (session.membership == 'pending') return const ServerPendingScreen();
    final me = session.me ?? const {};
    final username = me['username'] as String? ?? '';
    final displayName = me['displayName'] as String? ?? username;
    return _SessionScope(
      uid: session.uid!,
      username: username,
      displayName: displayName.isEmpty ? username : displayName,
      child: const HomeScreen(),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  String? _uid;
  Stream<UserModel?>? _profile;

  /// The identity cached from the last time the server answered, once the
  /// owner has chosen to go in without waiting for it.
  ({String username, String displayName})? _offline;
  String? _cachedFor;

  Stream<UserModel?> _profileStream(String uid) {
    if (_uid != uid || _profile == null) {
      _uid = uid;
      _profile = context
          .read<UserService>()
          .userStream(uid)
          .asBroadcastStream();
    }
    return _profile!;
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final uid = auth.currentUid;
    if (uid == null) {
      _uid = null;
      _profile = null;
      _offline = null;
      return const AuthScreen();
    }

    return StreamBuilder<UserModel?>(
      stream: _profileStream(uid),
      builder: (context, snapshot) {
        final data = snapshot.data;
        final username = data?.username;
        if (data != null && username != null && username.isNotEmpty) {
          final displayName = data.displayName.isEmpty
              ? username
              : data.displayName;
          _remember(uid, username, displayName);
          return _SessionScope(
            uid: uid,
            username: username,
            displayName: displayName,
            child: const HomeScreen(),
          );
        }

        final unknown =
            snapshot.connectionState == ConnectionState.waiting ||
            snapshot.hasError;
        if (unknown) {
          final offline = _offline;
          if (offline != null) {
            return _SessionScope(
              uid: uid,
              username: offline.username,
              displayName: offline.displayName,
              child: const HomeScreen(),
            );
          }
          return ConnectingScreen(
            uid: uid,
            onEnterOffline: (identity) => setState(() => _offline = identity),
          );
        }
        return const UsernameSetupScreen();
      },
    );
  }

  /// Saves the identity for opening without the server next time.
  void _remember(String uid, String username, String displayName) {
    final key = '$uid|$username|$displayName';
    if (_cachedFor == key) return;
    _cachedFor = key;
    unawaited(
      AppSettings.cacheIdentity(
        uid,
        username: username,
        displayName: displayName,
      ),
    );
  }
}

class _SessionScope extends StatefulWidget {
  const _SessionScope({
    required this.uid,
    required this.username,
    required this.displayName,
    required this.child,
  });

  final String uid;
  final String username;
  final String displayName;
  final Widget child;

  @override
  State<_SessionScope> createState() => _SessionScopeState();
}

class _SessionScopeState extends State<_SessionScope> {
  @override
  void initState() {
    super.initState();
    _open();
    NotificationService.onOpenConversation = _openConversation;
    // A tap that launched the app from cold never reaches the callback above,
    // because the tap happened before this isolate existed.
    NotificationService.handleLaunch();
    // A tap on a message from this space while another was open.
    final pending = NotificationService.takePending();
    if (pending != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _openConversation(pending),
      );
    }
  }

  @override
  void dispose() {
    NotificationService.onOpenConversation = null;
    super.dispose();
  }

  Future<void> _openConversation(String peerUid) async {
    final db = context.read<LocalDb>();
    final contact = await db.contact(peerUid);
    if (contact == null) return;
    await navigatorKey.currentState?.push(
      PixelPageRoute(builder: (_) => ChatScreen(contact: contact)),
    );
  }

  @override
  void didUpdateWidget(_SessionScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uid != widget.uid) _open();
  }

  Future<void> _open() async {
    await context.read<SessionController>().open(
      widget.uid,
      username: widget.username,
      displayName: widget.displayName,
    );
    await BackgroundService.applyPreference();
  }

  @override
  Widget build(BuildContext context) {
    final ready = context.watch<SessionController>().isReady;
    if (!ready) {
      return const PixelLoadingView(label: 'opening transport');
    }
    return widget.child;
  }
}
