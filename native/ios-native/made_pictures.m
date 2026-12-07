// The slot the app drops its picture labelling into (DshMadePictureBridge.h).
#import "DshMadePictureBridge.h"

static dispatch_queue_t provider_queue(void) {
  static dispatch_queue_t queue;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    queue = dispatch_queue_create("com.wsw.dsh-ios.made-pictures", DISPATCH_QUEUE_SERIAL);
  });
  return queue;
}

static id<DshMadePictureProviding> sProvider;

void DshMadePictureSetProvider(id<DshMadePictureProviding> provider) {
  dispatch_sync(provider_queue(), ^{ sProvider = provider; });
}

NSURL *DshMadePictureLabelledCopy(NSURL *url) {
  __block id<DshMadePictureProviding> provider;
  dispatch_sync(provider_queue(), ^{ provider = sProvider; });
  return [provider labelledCopyOfItemAtURL:url];
}

void DshMadePictureDiscard(NSURL *copy) {
  if (copy == nil) return;
  [NSFileManager.defaultManager removeItemAtURL:copy.URLByDeletingLastPathComponent error:NULL];
}
