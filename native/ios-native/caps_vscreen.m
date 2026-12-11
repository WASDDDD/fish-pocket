// vscreen: the agent's own display, which it fills, clicks, types into and reads
// back.
//
// The screen is the app's: a WKWebView that belongs to a conversation, kept by
// the app's Swift side whether or not the workbench is showing it, so the agent
// can draw on a screen the user has not looked at yet and the user can watch
// when they do (Workbench → 虚拟屏). It is not the browser: its store is
// non-persistent, nothing in it is signed in to anything, and it cannot navigate
// anywhere — the only content it ever holds is the HTML the agent hands it.
//
// No permission and no write policy: nothing here touches the user's data, and
// nothing it draws leaves the phone on its own.
//
// An operation that shows something answers with the picture as base64 JPEG; the
// engine puts it in its attachment store, which is how an image reaches the
// model.
//
// This file is only a shim. The screen lives in Swift (DshVScreenBridge.h says
// why), and so do its operations, their arguments and the checks on them: a new
// one is written there alone.
#import "dsh_ios_native.h"
#import "DshVScreenBridge.h"

static NSString *const kNoVScreenMessage =
    @"the app has not registered its virtual screen, so nothing was drawn";

static dispatch_queue_t vscreen_provider_queue(void) {
  static dispatch_queue_t queue;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    queue = dispatch_queue_create("com.wsw.dsh-ios.vscreen-provider", DISPATCH_QUEUE_SERIAL);
  });
  return queue;
}

static id<DshVScreenProviding> sVScreenProvider;

void DshVScreenSetProvider(id<DshVScreenProviding> provider) {
  dispatch_sync(vscreen_provider_queue(), ^{ sVScreenProvider = provider; });
}

static id<DshVScreenProviding> current_vscreen_provider(void) {
  __block id<DshVScreenProviding> provider;
  dispatch_sync(vscreen_provider_queue(), ^{ provider = sVScreenProvider; });
  return provider;
}

NSDictionary<NSString *, id> *DshVScreenCatalog(void) {
  id<DshVScreenProviding> provider = current_vscreen_provider();
  NSDictionary *catalog = provider == nil ? nil : [provider catalog];
  return [catalog isKindOfClass:NSDictionary.class] ? catalog : @{};
}

void dsh_native_vscreen(NSString *op, NSDictionary *args, DshNativeReply reply) {
  NSString *session = args[@"session"];
  if (![session isKindOfClass:NSString.class] || session.length == 0) {
    // The engine's own tool always sends it; only a direct caller can forget.
    reply(nil, @"vscreen needs 'session': which conversation's screen to use");
    return;
  }
  id<DshVScreenProviding> provider = current_vscreen_provider();
  if (provider == nil) {
    reply(nil, kNoVScreenMessage);
    return;
  }
  [provider performOperation:op
                   arguments:args
                  completion:^(NSDictionary<NSString *, id> *answer, NSString *error) {
    reply(error == nil ? (answer ?: @{}) : nil, error);
  }];
}
