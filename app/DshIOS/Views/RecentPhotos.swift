import PhotosUI
import SwiftUI

/// The library's latest photos and videos in a row at the top of the ＋ tray (#366): the system's
/// own picker, embedded. It runs outside the app, so it asks for no permission and the app sees
/// only what is tapped; the agent's photo capability stays as the user set it. A tap puts the
/// photo in the draft at once, a second tap takes it out again; the tray stays up for more.
/// Photos already in the draft (picked here or in the full picker) open ticked.
struct RecentPhotos: View {
    let composer: ComposerModel
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @State private var picked: [PhotosPickerItem]

    static let height: CGFloat = 96

    /// iOS 26 leaves an empty strip above the embedded picker's grid; 18 and 27 start the grid at
    /// the top. It is drawn by the picker's own process (its content margins are already off on
    /// every edge), 10 or 16 pt on 26.5, iPhone and iPad, changing from one opening to the next.
    /// The picker is made 16 pt taller and its top is cut off, so the photos fill the row; when
    /// the strip is 10 pt, the thumbnails lose 6 pt at the top. In an overlay, so the row keeps
    /// its height: a taller child, even clipped, makes the list row that much taller.
    private static var topGap: CGFloat {
        if #available(iOS 27, *) { return 0 }
        if #available(iOS 26, *) { return 16 }
        return 0
    }

    init(composer: ComposerModel) {
        self.composer = composer
        let inDraft = composer.attachments.compactMap { composer.libraryAssets[$0.id] }
        _picked = State(initialValue: inDraft.map { PhotosPickerItem(itemIdentifier: $0) })
    }

    var body: some View {
        Color.clear
            .frame(height: Self.height)
            .overlay(alignment: .bottom) {
                PhotosPicker(selection: $picked, selectionBehavior: .continuousAndOrdered,
                             matching: .any(of: [.images, .videos]), preferredItemEncoding: .current,
                             photoLibrary: .shared()) {
                    EmptyView()
                }
                .photosPickerStyle(.compact)
                .photosPickerAccessoryVisibility(.hidden, edges: .all)
                .photosPickerDisabledCapabilities([.search, .collectionNavigation, .stagingArea, .selectionActions])
                .frame(height: Self.height + Self.topGap)
                // On iOS 26 the picker keeps the light or dark look it opened with; a new one
                // takes the current look. The selection is ours, so the ticks stay.
                .id(colorScheme)
            }
            .clipped()
            .onChange(of: picked) { old, new in
                let now = Set(new.compactMap(\.itemIdentifier))
                for (id, asset) in composer.libraryAssets where !now.contains(asset) {
                    composer.removeAttachment(id)
                }
                let before = Set(old.compactMap(\.itemIdentifier))
                for item in new {
                    guard let asset = item.itemIdentifier, !before.contains(asset), !composer.libraryAssets.values.contains(asset) else { continue }
                    Task { await add(item, asset: asset) }
                }
            }
    }

    private func add(_ item: PhotosPickerItem, asset: String) async {
        if item.isMovie {
            composer.readMovie { started in try await item.loadMovie(started: started) }
            composer.noteLibraryAsset(asset)
            return
        }
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        // Let go while it was read.
        guard picked.contains(where: { $0.itemIdentifier == asset }) else { return }
        if let refusal = composer.addImage(data: data) {
            // Not in the draft, so not ticked either.
            picked.removeAll { $0.itemIdentifier == asset }
            app.showToast(refusal)
        } else {
            composer.noteLibraryAsset(asset)
        }
    }
}

extension ComposerModel {
    /// The attachment just added came from this library photo (`libraryAssets`).
    func noteLibraryAsset(_ asset: String?) {
        guard let asset, let id = attachments.last?.id else { return }
        libraryAssets[id] = asset
    }
}
