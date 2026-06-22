#import "UdpPlugin.h"

#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <errno.h>

// ----------------------------------------------
// Per-socket state
// ----------------------------------------------

@interface UdpSocket : NSObject
@property (nonatomic) int fd;
@property (nonatomic, copy) NSString* eventCallbackId;
@property (nonatomic) BOOL running;
@end

@implementation UdpSocket
@end

// ----------------------------------------------
// Plugin
// ----------------------------------------------

@interface UdpPlugin ()
@property (nonatomic, strong) NSMutableDictionary<NSNumber*, UdpSocket*>* sockets;
@property (nonatomic) int nextSocketId;
@end

@implementation UdpPlugin

- (void)pluginInitialize
{
    self.sockets = [NSMutableDictionary dictionary];
    self.nextSocketId = 1;
}

- (UdpSocket*)socketForCommand:(CDVInvokedUrlCommand*)command
{
    NSNumber* sid = [command argumentAtIndex:0];
    return sid ? self.sockets[sid] : nil;
}

- (void)sendError:(NSString*)message callbackId:(NSString*)callbackId
{
    CDVPluginResult* result = [CDVPluginResult resultWithStatus:CDVCommandStatus_ERROR
                                                messageAsString:message];
    [self.commandDelegate sendPluginResult:result callbackId:callbackId];
}

- (void)create:(CDVInvokedUrlCommand*)command
{
    NSDictionary* options = [command argumentAtIndex:0 withDefault:@{}];
    BOOL reuseAddr = [[options objectForKey:@"reuseAddr"] boolValue];

    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) {
        [self sendError:[NSString stringWithFormat:@"socket() failed: %d", errno]
             callbackId:command.callbackId];
        return;
    }

    // Prevent SIGPIPE from killing the whole app. iOS tears the UDP socket down
    // while the app is backgrounded; the next sendto() on that broken fd would
    // otherwise raise SIGPIPE (default action: terminate the process — with no
    // crash report). SO_NOSIGPIPE makes send fail with EPIPE instead, which the
    // JS layer handles by recreating the socket.
    int noSigPipe = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, sizeof(noSigPipe));

    if (reuseAddr) {
        int one = 1;
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &one, sizeof(one));
    }

    UdpSocket* sock = [[UdpSocket alloc] init];
    sock.fd = fd;
    sock.running = NO;

    NSNumber* sid = @(self.nextSocketId++);
    self.sockets[sid] = sock;

    CDVPluginResult* result = [CDVPluginResult resultWithStatus:CDVCommandStatus_OK
                                                    messageAsInt:[sid intValue]];
    [self.commandDelegate sendPluginResult:result callbackId:command.callbackId];
}

- (void)registerEvents:(CDVInvokedUrlCommand*)command
{
    UdpSocket* sock = [self socketForCommand:command];
    if (!sock) { [self sendError:@"Unknown socket" callbackId:command.callbackId]; return; }

    sock.eventCallbackId = command.callbackId;
    sock.running = YES;

    const int fd = sock.fd;
    __weak UdpPlugin* weakSelf = self;

    [self.commandDelegate runInBackground:^{
        const int bufSize = 65536;
        char* buffer = malloc(bufSize);
        if (!buffer) return;

        while (sock.running) {
            struct sockaddr_in from;
            socklen_t fromLen = sizeof(from);
            ssize_t n = recvfrom(fd, buffer, bufSize, 0, (struct sockaddr*)&from, &fromLen);
            if (n < 0) {
                break; // socket closed or fatal error
            }
            if (!sock.running) break;

            NSString* data = [[NSString alloc] initWithBytes:buffer
                                                      length:n
                                                    encoding:NSUTF8StringEncoding];
            if (!data) data = @"";
            const char* addr = inet_ntoa(from.sin_addr);
            NSString* address = addr ? [NSString stringWithUTF8String:addr] : @"";
            int port = ntohs(from.sin_port);

            NSDictionary* msg = @{
                @"type": @"message",
                @"data": data,
                @"address": address,
                @"port": @(port)
            };

            CDVPluginResult* result = [CDVPluginResult resultWithStatus:CDVCommandStatus_OK
                                                    messageAsDictionary:msg];
            [result setKeepCallbackAsBool:YES];
            [weakSelf.commandDelegate sendPluginResult:result callbackId:sock.eventCallbackId];
        }

        free(buffer);
    }];
}

- (void)bind:(CDVInvokedUrlCommand*)command
{
    UdpSocket* sock = [self socketForCommand:command];
    if (!sock) { [self sendError:@"Unknown socket" callbackId:command.callbackId]; return; }

    int port = [[command argumentAtIndex:1 withDefault:@0] intValue];

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_ANY);
    addr.sin_port = htons(port);

    if (bind(sock.fd, (struct sockaddr*)&addr, sizeof(addr)) < 0) {
        [self sendError:[NSString stringWithFormat:@"bind() failed: %d", errno]
             callbackId:command.callbackId];
        return;
    }

    int boundPort = port;
    struct sockaddr_in local;
    socklen_t len = sizeof(local);
    if (getsockname(sock.fd, (struct sockaddr*)&local, &len) == 0) {
        boundPort = ntohs(local.sin_port);
    }

    CDVPluginResult* result = [CDVPluginResult resultWithStatus:CDVCommandStatus_OK
                                                    messageAsInt:boundPort];
    [self.commandDelegate sendPluginResult:result callbackId:command.callbackId];
}

- (void)send:(CDVInvokedUrlCommand*)command
{
    UdpSocket* sock = [self socketForCommand:command];
    if (!sock) { [self sendError:@"Unknown socket" callbackId:command.callbackId]; return; }

    NSString* data = [command argumentAtIndex:1 withDefault:@""];
    int port = [[command argumentAtIndex:2 withDefault:@0] intValue];
    NSString* address = [command argumentAtIndex:3 withDefault:@""];
    NSString* callbackId = command.callbackId;
    const int fd = sock.fd;

    [self.commandDelegate runInBackground:^{
        struct sockaddr_in dest;
        memset(&dest, 0, sizeof(dest));
        dest.sin_family = AF_INET;
        dest.sin_port = htons(port);
        if (inet_pton(AF_INET, [address UTF8String], &dest.sin_addr) != 1) {
            [self sendError:[NSString stringWithFormat:@"Invalid address: %@", address]
                 callbackId:callbackId];
            return;
        }

        NSData* payload = [data dataUsingEncoding:NSUTF8StringEncoding];
        ssize_t sent = sendto(fd, payload.bytes, payload.length, 0,
                              (struct sockaddr*)&dest, sizeof(dest));

        CDVPluginResult* result;
        if (sent < 0) {
            result = [CDVPluginResult resultWithStatus:CDVCommandStatus_ERROR
                                       messageAsString:[NSString stringWithFormat:@"send() failed: %d", errno]];
        } else {
            result = [CDVPluginResult resultWithStatus:CDVCommandStatus_OK
                                          messageAsInt:(int)sent];
        }
        [self.commandDelegate sendPluginResult:result callbackId:callbackId];
    }];
}

- (void)setBroadcast:(CDVInvokedUrlCommand*)command
{
    UdpSocket* sock = [self socketForCommand:command];
    if (!sock) { [self sendError:@"Unknown socket" callbackId:command.callbackId]; return; }

    int enabled = [[command argumentAtIndex:1 withDefault:@NO] boolValue] ? 1 : 0;
    setsockopt(sock.fd, SOL_SOCKET, SO_BROADCAST, &enabled, sizeof(enabled));

    [self.commandDelegate sendPluginResult:[CDVPluginResult resultWithStatus:CDVCommandStatus_OK]
                                callbackId:command.callbackId];
}

- (void)setMulticastTTL:(CDVInvokedUrlCommand*)command
{
    UdpSocket* sock = [self socketForCommand:command];
    if (!sock) { [self sendError:@"Unknown socket" callbackId:command.callbackId]; return; }

    u_char ttl = (u_char)[[command argumentAtIndex:1 withDefault:@1] intValue];
    setsockopt(sock.fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, sizeof(ttl));

    [self.commandDelegate sendPluginResult:[CDVPluginResult resultWithStatus:CDVCommandStatus_OK]
                                callbackId:command.callbackId];
}

- (void)close:(CDVInvokedUrlCommand*)command
{
    NSNumber* sid = [command argumentAtIndex:0];
    UdpSocket* sock = sid ? self.sockets[sid] : nil;
    if (sock) {
        sock.running = NO;
        if (sock.fd >= 0) {
            close(sock.fd); // unblocks recvfrom on the background thread
            sock.fd = -1;
        }
        [self.sockets removeObjectForKey:sid];
    }
    [self.commandDelegate sendPluginResult:[CDVPluginResult resultWithStatus:CDVCommandStatus_OK]
                                callbackId:command.callbackId];
}

- (void)dispose
{
    for (UdpSocket* sock in self.sockets.allValues) {
        sock.running = NO;
        if (sock.fd >= 0) { close(sock.fd); sock.fd = -1; }
    }
    [self.sockets removeAllObjects];
    [super dispose];
}

@end
