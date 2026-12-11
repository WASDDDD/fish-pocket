// How the agent's virtual screen reaches the app that renders it.
//
// A virtual screen is a display this app owns and the agent draws on: it writes
// the HTML, looks at the result, clicks by coordinate, types, and reads the
// screen back as text or as pixels. It is deliberately not the browser — none of
// the pages the user signed in to is reachable from it, its storage is thrown
// away with the screen, and it has no address bar to leave by — so it is where a
// form, a chart or a small interface is built and then looked at.
//
// Like the browser, the operations are listed by the app (`catalog`), not by the
// dispatcher's table: the operations, their arguments and the sentences the
// model reads about them all live in Swift (VScreenCatalog.swift), so a new
// screen ability is written in one place. The dispatcher still refuses any
// operation the catalog does not name, and the engine builds its command and
// tool from the same catalog.
#ifndef DSH_VSCREEN_BRIDGE_H
#define DSH_VSCREEN_BRIDGE_H

#import <Foundation/Foundation.h>
#import "dsh_ios_native.h"

NS_ASSUME_NONNULL_BEGIN

/// What the app implements so the vscreen capability has something to draw on.
///
/// Arguments arrive with `session` checked (a non-empty string) and the
/// operation checked against the catalog; the provider checks the rest itself,
/// against the same catalog, and answers with plain dictionaries.
///
/// The completion is called exactly once, on any thread, with exactly one of
/// its two arguments non-nil. It must be called even when the screen never
/// answers: every wait inside a provider has a deadline.
@protocol DshVScreenProviding <NSObject>

/// What a screen can do: `{description, actions: [{name, does, takes, needs,
/// image}], params: [{name, schema}]}`. Plain JSON values, the same every time,
/// safe to read from any thread: the engine reads it once, on its own thread, to
/// build the `vscreen` command and the tool behind it.
- (NSDictionary<NSString *, id> *)catalog;

- (void)performOperation:(NSString *)op
               arguments:(NSDictionary<NSString *, id> *)args
              completion:(void (^)(NSDictionary<NSString *, id> *_Nullable answer,
                                   NSString *_Nullable error))done;

@end

/// Registered once by the app at launch, next to the browser's provider.
void DshVScreenSetProvider(id<DshVScreenProviding> _Nullable provider);

/// The registered provider's catalog, or an empty one when there is none yet.
NSDictionary<NSString *, id> *DshVScreenCatalog(void);

void dsh_native_vscreen(NSString *op, NSDictionary *args, DshNativeReply reply);

NS_ASSUME_NONNULL_END

#endif
