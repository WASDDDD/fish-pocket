import PhotosUI
import SwiftUI

/// The library's latest photos and videos in a row at the top of the ＋ tray (#366): the system's
/// own picker, embedded. It runs outside the app, so it asks for no permission and the app sees
/// only what is tapped; the agent's photo capability stays as the user set it. A tap puts the
/// photo in the draft at once, a second tap takes it out again; the tray stays up for more.
/// Photos already in the draft (picked here or in the full picker) open ticked.
struct RecentPhotos: View {
    let draft: LibraryDraft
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

    init(draft: LibraryDraft) {
        self.draft = draft
        _picked = State(initialValue: draft.assets().map { PhotosPickerItem(itemIdentifier: $0) })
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
                let inDraft = Set(draft.assets())
                for asset in inDraft.subtracting(now) { draft.remove(asset) }
                let before = Set(old.compactMap(\.itemIdentifier))
                for item in new {
                    guard let asset = item.itemIdentifier, !before.contains(asset), !inDraft.contains(asset) else { continue }
                    Task { await add(item, asset: asset) }
                }
            }
    }

    private func add(_ item: PhotosPickerItem, asset: String) async {
        if let refusal = await draft.add(item, asset) {
            // Not in the draft, so not ticked either.
            picked.removeAll { $0.itemIdentifier == asset }
            app.showToast(refusal)
        } else if !picked.contains(where: { $0.itemIdentifier == asset }) {
            // Let go while it was read.
            draft.remove(asset)
        }
    }
}

/// Where the photo row puts what is tapped: a conversation's draft, or a remote one's.
struct LibraryDraft {
    /// The library photos and videos in the draft, by the library's identifier and in the
    /// draft's order: shown ticked, numbered in that order where the picker numbers them.
    var assets: @MainActor () -> [String]
    /// Puts one in the draft; what to tell the user instead when it cannot go in.
    var add: @MainActor (_ item: PhotosPickerItem, _ asset: String) async -> String?
    /// Takes one out of the draft again; nothing when it is not there.
    var remove: @MainActor (_ asset: String) -> Void
}

extension ComposerModel {
    var libraryDraft: LibraryDraft {
        LibraryDraft(
            assets: { [weak self] in
                guard let self else { return [] }
                return attachments.compactMap { self.libraryAssets[$0.id] }
            },
            add: { [weak self] item, asset in await self?.addLibraryItem(item, asset: asset) },
            remove: { [weak self] asset in
                guard let self else { return }
                for (id, from) in libraryAssets where from == asset { removeAttachment(id) }
            })
    }

    private func addLibraryItem(_ item: PhotosPickerItem, asset: String) async -> String? {
        if item.isMovie {
            readMovie { started in try await item.loadMovie(started: started) }
            noteLibraryAsset(asset)
            return nil
        }
        guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
        if let refusal = addImage(data: data) { return refusal }
        noteLibraryAsset(asset)
        return nil
    }

    /// The attachment just added came from this library photo (`libraryAssets`).
    func noteLibraryAsset(_ asset: String?) {
        guard let asset, let id = attachments.last?.id else { return }
        libraryAssets[id] = asset
    }
}
