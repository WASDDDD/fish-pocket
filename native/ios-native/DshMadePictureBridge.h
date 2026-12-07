// How a picture the image tools made gets its AI label on the way out of the app.
//
// `photos save` and `files export` hand workspace files to the user. In the mainland edition a
// picture the image tools made leaves with 「AI生成」 drawn on it, unless its maker drew a mark of
// its own, the same as when the conversation's picture viewer shares it. Which pictures those are
// and the drawing both live in Swift beside that viewer (MadePictures.swift), so this file is the
// seam, in the shape of the other providers.
#ifndef DSH_MADE_PICTURE_BRIDGE_H
#define DSH_MADE_PICTURE_BRIDGE_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// What the app implements so the two capabilities can label what they hand out.
@protocol DshMadePictureProviding <NSObject>

/// The item to hand out in place of the file or folder at `url`: a copy in a temporary
/// directory under the same name (an extension can change when the format cannot be written
/// back), with every made picture in it labelled. Nil when nothing in it needs a label, and it
/// goes out as it is. The caller removes the copy's directory once it has been handed on.
/// Called off the main thread.
- (nullable NSURL *)labelledCopyOfItemAtURL:(NSURL *)url;

@end

/// Registered once by the app at launch, next to the other providers.
void DshMadePictureSetProvider(id<DshMadePictureProviding> _Nullable provider);

/// `url`'s labelled copy, or nil when there is no provider or nothing in it to label.
NSURL *_Nullable DshMadePictureLabelledCopy(NSURL *url);

/// Remove a copy `DshMadePictureLabelledCopy` returned, with the directory it was made in.
void DshMadePictureDiscard(NSURL *_Nullable copy);

NS_ASSUME_NONNULL_END

#endif
