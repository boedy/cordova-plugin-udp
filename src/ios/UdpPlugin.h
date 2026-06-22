#import <Cordova/CDV.h>

@interface UdpPlugin : CDVPlugin

- (void)create:(CDVInvokedUrlCommand*)command;
- (void)registerEvents:(CDVInvokedUrlCommand*)command;
- (void)bind:(CDVInvokedUrlCommand*)command;
- (void)send:(CDVInvokedUrlCommand*)command;
- (void)setBroadcast:(CDVInvokedUrlCommand*)command;
- (void)setMulticastTTL:(CDVInvokedUrlCommand*)command;
- (void)close:(CDVInvokedUrlCommand*)command;

@end
