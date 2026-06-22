# cordova-plugin-udp

Minimal UDP datagram sockets for Cordova (iOS / Android).

This plugin is intentionally small. It exposes just enough of a `dgram`-like UDP
primitive that the **same** SSDP discovery logic used on Node/Electron can run
unchanged inside the Cordova WebView. It was built to replace the discovery half
of the heavyweight Connect-SDK plugin for **Sonos** discovery:

> send an SSDP `M-SEARCH`, receive the unicast responses, parse them in JS.

It is **not** a full socket library — no TCP, no `connect`, no binary framing.
Datagram payloads are UTF-8 strings (SSDP is text).

## Install

```bash
cordova plugin add /path/to/cordova-plugins/cordova-plugin-udp --link
```

The `--link` flag symlinks the plugin source into the platform projects so local
edits are picked up on the next `cordova prepare`.

## JavaScript API

Available as `cordova.plugins.udp` after `deviceready`.

```js
const udp = cordova.plugins.udp;

const socketId = await udp.create({ reuseAddr: true });

// Stream of incoming datagrams (kept-alive callback).
udp.registerEvents(socketId, (evt) => {
  // evt = { type: 'message', data: '<text>', address: '192.168.1.50', port: 1900 }
}, (err) => console.error(err));

await udp.bind(socketId, 9100);     // resolves the bound port
await udp.setBroadcast(socketId, true);
await udp.setMulticastTTL(socketId, 2);
await udp.send(socketId, mSearchString, 1900, '239.255.255.250');

await udp.close(socketId);
```

| Method | Returns | Notes |
| --- | --- | --- |
| `create(options)` | `Promise<socketId>` | `options.reuseAddr` sets `SO_REUSEADDR`/`SO_REUSEPORT`. |
| `registerEvents(id, onEvent, onError)` | — | Long-lived; `onEvent` fires per datagram. |
| `bind(id, port)` | `Promise<boundPort>` | `port = 0` binds an ephemeral port. |
| `send(id, data, port, address)` | `Promise<bytesSent>` | `data` is sent as UTF-8. |
| `setBroadcast(id, enabled)` | `Promise` | Enables sending to `255.255.255.255`. |
| `setMulticastTTL(id, ttl)` | `Promise` | `IP_MULTICAST_TTL`. |
| `close(id)` | `Promise` | Closes the socket and stops the receive loop. |

## Platform notes

### iOS

* Implemented with BSD sockets (`socket`/`bind`/`sendto`/`recvfrom`). The receive
  loop runs on a background queue and delivers datagrams via a kept-alive Cordova
  callback.
* **Local Network permission** — iOS shows a prompt the first time the app talks
  to the local network. Add `NSLocalNetworkUsageDescription` to the app's
  `Info.plist` (the Atmosphere app already declares this in `config.xml`).
* **Multicast entitlement** — since iOS 14, sending to multicast/broadcast
  addresses (`239.255.255.250`, `255.255.255.255`) requires the
  `com.apple.developer.networking.multicast` entitlement. This plugin's
  `plugin.xml` declares it (into `*-Debug.plist`/`*-Release.plist`), but the
  entitlement must still be **granted by Apple on your provisioning profile** —
  request it at
  <https://developer.apple.com/contact/request/networking-multicast>. If
  discovery finds nothing on iOS 14+, a missing/ungranted entitlement is almost
  certainly the cause.

### Android

* Implemented with `MulticastSocket`. The receive loop runs on its own thread;
  `bind`/`send` run on the Cordova thread pool (network on the main thread throws).
* Acquires a `WifiManager.MulticastLock` while sockets are open. Requires
  `CHANGE_WIFI_MULTICAST_STATE` and `ACCESS_WIFI_STATE` (added by this plugin's
  `plugin.xml`).

## License

Apache-2.0
