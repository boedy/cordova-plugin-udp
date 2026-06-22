package fm.kollekt.udp;

import android.content.Context;
import android.net.wifi.WifiManager;

import org.apache.cordova.CallbackContext;
import org.apache.cordova.CordovaPlugin;
import org.apache.cordova.PluginResult;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.net.DatagramPacket;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.MulticastSocket;
import java.net.SocketAddress;
import java.nio.charset.Charset;
import java.util.HashMap;
import java.util.Map;

/**
 * Minimal UDP datagram sockets for Cordova, modelled loosely on Node's dgram so
 * the same SSDP discovery logic can run in the WebView. Built for Sonos
 * discovery: send an M-SEARCH, receive the unicast responses.
 */
public class UdpPlugin extends CordovaPlugin {

    private static final Charset UTF8 = Charset.forName("UTF-8");

    private final Map<Integer, SocketHolder> sockets = new HashMap<Integer, SocketHolder>();
    private int nextSocketId = 1;
    private WifiManager.MulticastLock multicastLock;

    private static class SocketHolder {
        MulticastSocket socket;
        CallbackContext eventCallback;
        Thread receiveThread;
        volatile boolean running;
    }

    @Override
    public boolean execute(String action, JSONArray data, CallbackContext callbackContext) throws JSONException {
        if (action.equals("create")) {
            create(data.optJSONObject(0), callbackContext);
        } else if (action.equals("registerEvents")) {
            registerEvents(data.getInt(0), callbackContext);
        } else if (action.equals("bind")) {
            bind(data.getInt(0), data.getInt(1), callbackContext);
        } else if (action.equals("send")) {
            send(data.getInt(0), data.getString(1), data.getInt(2), data.getString(3), callbackContext);
        } else if (action.equals("setBroadcast")) {
            setBroadcast(data.getInt(0), data.getBoolean(1), callbackContext);
        } else if (action.equals("setMulticastTTL")) {
            setMulticastTTL(data.getInt(0), data.getInt(1), callbackContext);
        } else if (action.equals("close")) {
            close(data.getInt(0), callbackContext);
        } else {
            return false;
        }
        return true;
    }

    private synchronized void create(JSONObject options, CallbackContext cb) {
        try {
            boolean reuseAddr = options != null && options.optBoolean("reuseAddr", false);

            MulticastSocket socket = new MulticastSocket((SocketAddress) null); // unbound
            socket.setReuseAddress(reuseAddr);

            SocketHolder holder = new SocketHolder();
            holder.socket = socket;
            int id = nextSocketId++;
            sockets.put(id, holder);

            acquireMulticastLock();

            cb.sendPluginResult(new PluginResult(PluginResult.Status.OK, id));
        } catch (Exception e) {
            cb.error("create failed: " + e.getMessage());
        }
    }

    private synchronized void registerEvents(final int socketId, final CallbackContext cb) {
        final SocketHolder holder = sockets.get(socketId);
        if (holder == null) {
            cb.error("Unknown socket");
            return;
        }
        holder.eventCallback = cb;
        holder.running = true;

        holder.receiveThread = new Thread(new Runnable() {
            @Override
            public void run() {
                byte[] buf = new byte[65536];
                // Bounded receive: receive() synchronizes on the socket and holds
                // that monitor for the whole blocking wait. A finite timeout makes
                // it release the monitor periodically so setBroadcast/setTimeToLive
                // (which need the same monitor) can never freeze the bridge thread.
                try {
                    holder.socket.setSoTimeout(2000);
                } catch (Exception ignored) {
                    // best effort
                }
                while (holder.running) {
                    try {
                        DatagramPacket packet = new DatagramPacket(buf, buf.length);
                        holder.socket.receive(packet);
                        if (!holder.running) break;

                        String text = new String(packet.getData(), packet.getOffset(), packet.getLength(), UTF8);
                        JSONObject msg = new JSONObject();
                        msg.put("type", "message");
                        msg.put("data", text);
                        msg.put("address", packet.getAddress() != null ? packet.getAddress().getHostAddress() : "");
                        msg.put("port", packet.getPort());

                        PluginResult result = new PluginResult(PluginResult.Status.OK, msg);
                        result.setKeepCallback(true);
                        holder.eventCallback.sendPluginResult(result);
                    } catch (java.net.SocketTimeoutException te) {
                        // Idle wakeup so the socket monitor is released; keep looping.
                    } catch (Exception e) {
                        break; // socket closed or fatal receive error
                    }
                }
            }
        }, "udp-recv-" + socketId);
        holder.receiveThread.start();
    }

    private void bind(final int socketId, final int port, final CallbackContext cb) {
        final SocketHolder holder = sockets.get(socketId);
        if (holder == null) {
            cb.error("Unknown socket");
            return;
        }
        cordova.getThreadPool().execute(new Runnable() {
            @Override
            public void run() {
                try {
                    holder.socket.bind(new InetSocketAddress(port));
                    cb.sendPluginResult(new PluginResult(PluginResult.Status.OK, holder.socket.getLocalPort()));
                } catch (Exception e) {
                    cb.error("bind failed: " + e.getMessage());
                }
            }
        });
    }

    private void send(final int socketId, final String dataStr, final int port,
                      final String address, final CallbackContext cb) {
        final SocketHolder holder = sockets.get(socketId);
        if (holder == null) {
            cb.error("Unknown socket");
            return;
        }
        cordova.getThreadPool().execute(new Runnable() {
            @Override
            public void run() {
                try {
                    byte[] bytes = dataStr.getBytes(UTF8);
                    InetAddress addr = InetAddress.getByName(address);
                    DatagramPacket packet = new DatagramPacket(bytes, bytes.length, addr, port);
                    holder.socket.send(packet);
                    cb.sendPluginResult(new PluginResult(PluginResult.Status.OK, bytes.length));
                } catch (Exception e) {
                    cb.error("send failed: " + e.getMessage());
                }
            }
        });
    }

    private void setBroadcast(final int socketId, final boolean enabled, final CallbackContext cb) {
        final SocketHolder holder = sockets.get(socketId);
        if (holder == null) {
            cb.error("Unknown socket");
            return;
        }
        try {
            holder.socket.setBroadcast(enabled);
            cb.success();
        } catch (Exception e) {
            cb.error("setBroadcast failed: " + e.getMessage());
        }
    }

    private void setMulticastTTL(final int socketId, final int ttl, final CallbackContext cb) {
        final SocketHolder holder = sockets.get(socketId);
        if (holder == null) {
            cb.error("Unknown socket");
            return;
        }
        try {
            holder.socket.setTimeToLive(ttl);
            cb.success();
        } catch (Exception e) {
            cb.error("setMulticastTTL failed: " + e.getMessage());
        }
    }

    private synchronized void close(final int socketId, final CallbackContext cb) {
        SocketHolder holder = sockets.remove(socketId);
        if (holder != null) {
            holder.running = false;
            if (holder.socket != null && !holder.socket.isClosed()) {
                holder.socket.close(); // unblocks receive()
            }
            if (holder.receiveThread != null) {
                holder.receiveThread.interrupt();
            }
        }
        if (sockets.isEmpty()) {
            releaseMulticastLock();
        }
        cb.success();
    }

    private synchronized void acquireMulticastLock() {
        if (multicastLock != null) return;
        try {
            Context ctx = cordova.getActivity().getApplicationContext();
            WifiManager wifi = (WifiManager) ctx.getSystemService(Context.WIFI_SERVICE);
            if (wifi != null) {
                multicastLock = wifi.createMulticastLock("cordova-plugin-udp");
                multicastLock.setReferenceCounted(false);
                multicastLock.acquire();
            }
        } catch (Exception e) {
            // Best effort: unicast responses to our own M-SEARCH arrive without it.
        }
    }

    private synchronized void releaseMulticastLock() {
        try {
            if (multicastLock != null && multicastLock.isHeld()) {
                multicastLock.release();
            }
        } catch (Exception e) {
            // ignore
        }
        multicastLock = null;
    }

    @Override
    public void onDestroy() {
        synchronized (this) {
            for (SocketHolder holder : sockets.values()) {
                holder.running = false;
                if (holder.socket != null && !holder.socket.isClosed()) {
                    holder.socket.close();
                }
            }
            sockets.clear();
            releaseMulticastLock();
        }
        super.onDestroy();
    }
}
