// LoRa <-> WiFi bridge. IDENTICAL firmware for both boards.
//
//   phone  --WiFi(SoftAP)-->  ESP8266  --LoRa 433MHz-->  ESP8266  --WiFi-->  phone
//
// Each board raises its own access point named "LoRaNode-<chipid>" and serves
// a WebSocket on 192.168.4.1:81. Anything the phone sends goes out over LoRa;
// anything arriving over LoRa is pushed to every connected phone.
//
// NOTE: this is SoftAP, not WiFi Direct. The ESP8266 SDK has no WiFi Direct
// (WiFi P2P) support at all. SoftAP gives the same router-free experience.

#include <ESP8266WiFi.h>
#include <WebSocketsServer.h>
#include <ArduinoJson.h>
#include <SPI.h>
#include <LoRa.h>

#define PIN_NSS   15   // D8
#define PIN_RST   16   // D0
#define PIN_DIO0   5   // D1

// ---------------------------------------------------------------- RF profile
//
// BENCH  - boards in the same room, antennas attached.
//          Low power on purpose: at +20 dBm and 30 cm apart the receiver sees
//          roughly +9 dBm, which is at the SX1278's absolute maximum input.
//          Close range plus high power damages receivers.
//
// RANGE  - for distance: +20 dBm (100 mW), the SX1278's full PA_BOOST
//          output, at SF9 (~5 dB more sensitivity than SF7). Roughly 23 dB
//          over BENCH, at ~1 s of airtime per full packet.
//          * Keep boards at least ~10 m apart: close up, +20 dBm can damage
//            the other board's receiver. The boards transmit only when a
//            phone asks, so flashing them side by side is safe.
//          * Licence-free use of 433-434 MHz is limited to about 10 mW
//            (+10 dBm) in India and the EU as we understand it; 100 mW is
//            for amateur licence holders (430-440 MHz). Set TX_POWER to 10
//            otherwise.
//          * The datasheet limits +20 dBm to a 1% duty cycle; short chat
//            messages stay well inside it.
//
// Set to 0 for BENCH, 1 for RANGE. Both boards must match: boards on
// different spreading factors cannot hear each other at all.
#define RANGE_MODE 1

#if RANGE_MODE
  #define TX_POWER      20   // dBm. Full power; see the notes above.
  #define SPREAD_FACTOR 9    // more margin for a weak far-end signal
#else
  #define TX_POWER      2    // dBm. Antennas alone give ~100 dB over bare pigtails.
  #define SPREAD_FACTOR 7    // ~60 ms airtime, snappy chat
#endif

#define AP_PASSWORD "loranode123"   // WPA2 needs >= 8 characters
#define WS_PORT     81

WebSocketsServer webSocket(WS_PORT);

String nodeName;
String apSsid;
String serialBuf;   // typing into the serial console also sends over LoRa

// ---------------------------------------------------------------- helpers

// Every frame goes to BOTH transports: WebSocket clients (phone over WiFi)
// and the serial port (phone over USB-OTG, or the laptop). One protocol, so
// the app parses the same JSON either way.
//
// Human-readable log lines are printed separately and never start with '{',
// which is how monitor.py and the app tell them apart.
void broadcast(const JsonDocument &doc) {
  String out;
  serializeJson(doc, out);
  webSocket.broadcastTXT(out);
  Serial.println(out);
}

void fillInfo(JsonDocument &doc) {
  doc["t"]    = "info";
  doc["node"] = nodeName;
  doc["ssid"] = apSsid;
  doc["sf"]   = SPREAD_FACTOR;
  doc["pwr"]  = TX_POWER;
}

void sendInfoTo(uint8_t client) {
  JsonDocument doc;
  fillInfo(doc);
  String out;
  serializeJson(doc, out);
  webSocket.sendTXT(client, out);
}

void sendInfoSerial() {
  JsonDocument doc;
  fillInfo(doc);
  String out;
  serializeJson(doc, out);
  Serial.println(out);
}

// ---------------------------------------------------------------- LoRa

void loraSend(const String &text) {
  LoRa.beginPacket();
  LoRa.print(nodeName);
  LoRa.print('|');
  LoRa.print(text);
  LoRa.endPacket();          // blocking: ~450 ms at SF10
  LoRa.receive();            // re-arm, or the radio goes deaf after sending

  JsonDocument doc;
  doc["t"]    = "tx";
  doc["from"] = nodeName;
  doc["text"] = text;
  broadcast(doc);          // echo back so the phone can confirm it went out
}

void loraPoll() {
  int sz = LoRa.parsePacket();
  if (!sz) return;

  String pkt = "";
  while (LoRa.available()) pkt += (char)LoRa.read();
  int rssi = LoRa.packetRssi();
  float snr = LoRa.packetSnr();

  // Re-arm before reporting. parsePacket() leaves the radio in standby after
  // a packet, and printing it to serial and WiFi takes long enough that a
  // reply arriving meanwhile was never heard at all.
  LoRa.parsePacket();

  String sender = "?", body = pkt;
  int bar = pkt.indexOf('|');
  if (bar > 0) {
    sender = pkt.substring(0, bar);
    body   = pkt.substring(bar + 1);
  }

  Serial.printf("LoRa RX [%s] %s  (RSSI %d, SNR %.1f)\n",
                sender.c_str(), body.c_str(), rssi, snr);

  JsonDocument doc;
  doc["t"]    = "rx";
  doc["from"] = sender;
  doc["text"] = body;
  doc["rssi"] = rssi;
  doc["snr"]  = snr;
  broadcast(doc);
}

// ---------------------------------------------------------------- WebSocket

void onWsEvent(uint8_t client, WStype_t type, uint8_t *payload, size_t len) {
  switch (type) {
    case WStype_CONNECTED:
      Serial.printf("WS client %u connected\n", client);
      sendInfoTo(client);
      break;

    case WStype_DISCONNECTED:
      Serial.printf("WS client %u disconnected\n", client);
      break;

    case WStype_TEXT: {
      JsonDocument doc;
      if (deserializeJson(doc, payload, len)) {
        Serial.println("WS: bad JSON, ignoring");
        return;
      }
      const char *t = doc["t"] | "";
      if (strcmp(t, "send") == 0) {
        String text = doc["text"] | "";
        if (text.length()) {
          Serial.printf("WS -> LoRa: %s\n", text.c_str());
          loraSend(text);
        }
      } else if (strcmp(t, "info") == 0) {
        sendInfoTo(client);
      }
      break;
    }

    default:
      break;
  }
}

// ---------------------------------------------------------------- setup

void setup() {
  // Must precede begin(). The default RX buffer is 256 bytes, and a data
  // frame arrives as a ~244-byte line — so while LoRa.endPacket() blocks and
  // nothing is draining the port, one line can overflow it. The tail then
  // arrives without its opening brace, falls through to the plain-text path
  // below, and gets broadcast over the air as a stray fragment.
  Serial.setRxBufferSize(1024);
  Serial.begin(115200);
  delay(200);

  nodeName = "NODE-" + String(ESP.getChipId() & 0xFFF, HEX);
  apSsid   = "LoRaNode-" + String(ESP.getChipId() & 0xFFF, HEX);

  Serial.println("\n\n=== LoRa <-> WiFi bridge ===");

  // --- LoRa ---
  LoRa.setPins(PIN_NSS, PIN_RST, PIN_DIO0);
  if (!LoRa.begin(433E6)) {
    Serial.println("FAIL - LoRa.begin() failed. Check wiring.");
    while (1) yield();
  }
  LoRa.setSpreadingFactor(SPREAD_FACTOR);
  LoRa.setSignalBandwidth(125E3);
  LoRa.setCodingRate4(5);
  LoRa.setPreambleLength(8);
  LoRa.setSyncWord(0x12);
  LoRa.setTxPower(TX_POWER);
  LoRa.enableCrc();
  LoRa.receive();

  // --- SoftAP ---
  WiFi.persistent(false);         // don't wear out flash rewriting config
  WiFi.mode(WIFI_AP);
  WiFi.softAP(apSsid.c_str(), AP_PASSWORD);

  // --- WebSocket ---
  webSocket.begin();
  webSocket.onEvent(onWsEvent);

  Serial.printf("Node    : %s\n", nodeName.c_str());
  Serial.printf("SSID    : %s\n", apSsid.c_str());
  Serial.printf("Password: %s\n", AP_PASSWORD);
  Serial.printf("WebSocket: ws://%s:%d\n", WiFi.softAPIP().toString().c_str(), WS_PORT);
  Serial.printf("LoRa    : 433 MHz, SF%d, %d dBm\n\n", SPREAD_FACTOR, TX_POWER);
}

// Handles one complete line from the serial port.
//
// Two callers, two formats, distinguished by the leading '{':
//   - the Flutter app over USB-OTG sends JSON, same protocol as the WebSocket
//   - a human at a terminal (or monitor.py) types plain text
//
// Keeping both means the USB transport and the debugging console coexist.
void handleSerialLine(const String &line) {
  if (line.startsWith("{")) {
    JsonDocument doc;
    if (deserializeJson(doc, line)) return;   // malformed, ignore silently

    const char *t = doc["t"] | "";
    if (strcmp(t, "send") == 0) {
      String text = doc["text"] | "";
      if (text.length()) {
        Serial.printf("USB -> LoRa: %s\n", text.c_str());
        loraSend(text);
      }
    } else if (strcmp(t, "info") == 0) {
      sendInfoSerial();
    }
    return;
  }

  // Only a human at a console should reach the air this way. Anything long,
  // or carrying the punctuation of a JSON payload, is the tail of a split
  // frame rather than something somebody typed — transmitting it wastes
  // airtime and collides with the real traffic.
  if (line.length() > 64 || line.indexOf('"') >= 0) {
    Serial.println("Ignored a serial fragment (not console input)");
    return;
  }

  Serial.printf("Serial -> LoRa: %s\n", line.c_str());
  loraSend(line);
}

void serialPoll() {
  while (Serial.available()) {
    char c = Serial.read();
    if (c == '\r') continue;
    if (c == '\n') {
      if (serialBuf.length()) {
        handleSerialLine(serialBuf);
        serialBuf = "";
      }
      continue;
    }
    if (serialBuf.length() < 250) serialBuf += c;
  }
}

void loop() {
  webSocket.loop();
  loraPoll();
  serialPoll();
  yield();
}
