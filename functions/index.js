/**
 * Wake-on-presence for P2P Chat.
 *
 * When a user comes online, anyone holding queued messages for them is sent a
 * silent data push telling their device to drain its outbox. The push carries
 * no message content — only "someone you owe messages to is reachable now" —
 * and the delivery itself happens device-to-device over WebRTC.
 *
 * The server therefore never sees a message, in transit or at rest. It only
 * knows *that* A has something queued for B, from the `pending` collection.
 *
 * Deploy as a Cloud Function (needs the Blaze plan), or run the same logic on
 * any host that can hold a service account — the Admin SDK calls below are
 * not Cloud Functions specific.
 */

const {
  onDocumentUpdated,
  onDocumentWritten,
} = require("firebase-functions/v2/firestore");
const { initializeApp } = require("firebase-admin/app");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const { getMessaging } = require("firebase-admin/messaging");

initializeApp();

const db = getFirestore();

/** How long a peer may stay quiet before we stop believing `isOnline`. */
const PRESENCE_STALE_MS = 2 * 60 * 1000;

/** Minimum gap between "you might have new messages" nudges per person. */
const NUDGE_COOLDOWN_MS = 15 * 60 * 1000;

/**
 * Presence is a heartbeat, not a fact: a phone that loses power cannot write
 * "offline", so a raw `isOnline` flag stays true forever. Mirrors `Presence`
 * in the app so both sides agree on who is reachable.
 */
function isLive(user) {
  if (!user || user.isOnline !== true) return false;
  const lastSeen = user.lastSeen?.toMillis?.();
  if (!lastSeen) return false;
  return Date.now() - lastSeen < PRESENCE_STALE_MS;
}

exports.wakeSendersOnPresence = onDocumentUpdated(
  "users/{uid}",
  async (event) => {
    const before = event.data?.before.data();
    const after = event.data?.after.data();
    if (!before || !after) return;

    // Only the offline -> online edge is interesting.
    if (before.isOnline === true || after.isOnline !== true) return;

    const recipientUid = event.params.uid;

    // Everyone currently holding messages for this user.
    const waiting = await db
      .collection("pending")
      .where("to", "==", recipientUid)
      .get();
    if (waiting.empty) return;

    const senderUids = waiting.docs.map((doc) => doc.data().from);
    const senders = await db.getAll(
      ...senderUids.map((uid) => db.collection("users").doc(uid))
    );

    const tokens = senders
      .map((snap) => snap.data()?.fcmToken)
      .filter((token) => typeof token === "string" && token.length > 0);

    if (tokens.length === 0) return;

    // Data-only payload: no notification block, so nothing is shown to the
    // user and the app is woken to do the delivery itself.
    await getMessaging().sendEachForMulticast({
      tokens,
      data: {
        type: "flush_outbox",
        peerUid: recipientUid,
      },
      android: {
        priority: "high",
      },
      apns: {
        headers: { "apns-priority": "5", "apns-push-type": "background" },
        payload: { aps: { "content-available": 1 } },
      },
    });
  }
);

/**
 * Tells someone that mail is waiting for them.
 *
 * Without this the delivery loop deadlocks: the sender is holding messages
 * and waiting for the recipient to appear, while the recipient has no reason
 * to open the app at all. This is the nudge that breaks the tie.
 *
 * The push is deliberately **contentless** — no sender, no text, not even a
 * count. Google's push infrastructure and anyone reading the lock screen
 * learn only that this device was nudged. The real sender and message appear
 * in a local notification once the message has actually arrived over a
 * peer-to-peer link and been decrypted on the device.
 */
exports.nudgeRecipientOnPending = onDocumentWritten(
  "pending/{flagId}",
  async (event) => {
    const after = event.data?.after?.data();
    // Deleted means the outbox drained — nothing to chase.
    if (!after) return;

    const recipientUid = after.to;
    if (!recipientUid) return;

    const recipientSnap = await db
      .collection("users")
      .doc(recipientUid)
      .get();
    const recipient = recipientSnap.data();
    if (!recipient) return;

    // Already reachable: `wakeSendersOnPresence` is about to run the real
    // delivery, so interrupting them would be noise.
    if (isLive(recipient)) return;

    const token = recipient.fcmToken;
    if (typeof token !== "string" || token.length === 0) return;

    // The cooldown lives outside `pending` on purpose: writing it back into
    // that document would retrigger this very function, forever.
    const nudgeRef = db.collection("nudges").doc(recipientUid);
    const last = (await nudgeRef.get()).data()?.lastNotifiedAt?.toMillis?.();
    if (last && Date.now() - last < NUDGE_COOLDOWN_MS) return;
    await nudgeRef.set({ lastNotifiedAt: FieldValue.serverTimestamp() });

    try {
      await getMessaging().send({
        token,
        notification: {
          title: "ByteChat",
          body: "You might have new messages",
        },
        // Lets a running app react instead of just showing the banner.
        data: { type: "pending_wake" },
        android: {
          priority: "high",
          notification: { channelId: "bytechat_messages", tag: "bytechat_pending" },
        },
        apns: {
          headers: { "apns-priority": "10" },
          payload: { aps: { sound: "default" } },
        },
      });
    } catch (error) {
      // A dead token is normal — the app was reinstalled or signed out. The
      // next `publishDeviceIdentity` replaces it.
      console.warn(`Nudge to ${recipientUid} failed: ${error.message}`);
    }
  }
);
