# ByteChat Server

Host your own ByteChat server. Desktop first (macOS, Windows, Linux),
Android too. Same styles, fonts and backgrounds as the chat app.

```bash
flutter run -d macos
```

It holds accounts, sealed mail for people who are away, presence and the
signals phones use to open direct links; it answers STUN for those links,
finds the router and forwards its port, and is the phones' notification
server. It cannot read a message.

See [docs/self-hosting.md](../docs/self-hosting.md).
