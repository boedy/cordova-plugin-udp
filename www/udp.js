/* global cordova */

// Minimal UDP datagram API for Cordova, modelled loosely on Node's dgram so the
// same SSDP discovery logic can run unchanged in the WebView.
//
// A socket is identified by a numeric `socketId` returned from `create`.
// One-shot operations (bind/send/setBroadcast/setMulticastTTL/close) return a
// Promise. `registerEvents` opens a long-lived stream of incoming datagrams via
// `onEvent`, each shaped as { type: 'message', data, address, port }.

var exec = require('cordova/exec');

var SERVICE = 'UdpPlugin';

function call(action, args) {
  return new Promise(function (resolve, reject) {
    exec(resolve, reject, SERVICE, action, args || []);
  });
}

module.exports = {
  // Create a UDP socket. options: { reuseAddr?: boolean }. Resolves socketId.
  create: function (options) {
    return call('create', [options || {}]);
  },

  // Subscribe to incoming datagrams / errors for a socket. The success callback
  // is kept alive and fires once per received packet.
  registerEvents: function (socketId, onEvent, onError) {
    exec(onEvent, onError, SERVICE, 'registerEvents', [socketId]);
  },

  // Bind to a local UDP port (0 = ephemeral). Resolves the bound port.
  bind: function (socketId, port) {
    return call('bind', [socketId, port || 0]);
  },

  // Send a UTF-8 string datagram to address:port. Resolves bytes sent.
  send: function (socketId, data, port, address) {
    return call('send', [socketId, String(data), port, address]);
  },

  setBroadcast: function (socketId, enabled) {
    return call('setBroadcast', [socketId, !!enabled]);
  },

  setMulticastTTL: function (socketId, ttl) {
    return call('setMulticastTTL', [socketId, ttl]);
  },

  close: function (socketId) {
    return call('close', [socketId]);
  }
};
