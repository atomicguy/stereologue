//
//  ReloadableImage.swift
//  Stereologue
//
//  A `LazyImage` whose failure is visible and recoverable: the failed state
//  is drawn distinctly and tapping it restarts the request.
//

import SwiftUI
import Nuke
import NukeUI

/// What a `ReloadableImage` shows while it has no image.
enum ImageLoadPhase {
    /// The request is in flight.
    case loading
    /// There is nothing to show: the card has no image ID (`reload` is `nil`),
    /// or the server answered 404/410. The server has been seen to answer that
    /// for an image it later served, so a request that got it still offers a
    /// retry.
    case missing(reload: (() -> Void)?)
    /// The request failed. Calling `reload` starts a fresh one.
    case failed(reload: () -> Void)
}

extension Error {
    /// Whether this is the image server saying the image does not exist
    /// (404/410), as opposed to a timeout or a dropped connection.
    var isMissingImage: Bool {
        guard case .dataLoadingFailed(let underlying)? = self as? ImagePipeline.Error,
              case .statusCodeUnacceptable(let code)? = underlying as? DataLoader.Error else {
            return false
        }
        return code == 404 || code == 410
    }
}

/// Wraps `LazyImage` with a distinct, tappable failed state.
///
/// `LazyImage` only starts a request when it appears or when its request
/// changes, so a cell whose download fails while it stays on screen (a
/// stalled NYPL connection, or the headset coming off mid-download on
/// visionOS) stays failed until it is scrolled away and back. This view hands
/// the placeholder a `reload` closure that gives the `LazyImage` a fresh
/// identity, which re-issues the request. Nuke never caches failures, so the
/// retry is a real download.
struct ReloadableImage<Content: View, Placeholder: View>: View {
    private let request: ImageRequest?
    private let priority: ImageRequest.Priority
    private let onCompletion: ((Result<ImageResponse, Error>) -> Void)?
    private let content: (Image) -> Content
    private let placeholder: (ImageLoadPhase) -> Placeholder

    /// Incremented by `reload`; used as the `LazyImage`'s identity.
    @State private var attempt = 0

    /// - Parameters:
    ///   - request: The image request, or `nil` to show the loading
    ///     placeholder permanently (a card with no image ID).
    ///   - priority: Request priority.
    ///   - onCompletion: Called once per attempt with the result.
    ///   - content: Renders the loaded image.
    ///   - placeholder: Renders the loading or failed state. For the failed
    ///     state, overlay an `ImageReloadButton` (or any control) that calls
    ///     the phase's `reload`.
    init(
        request: ImageRequest?,
        priority: ImageRequest.Priority = .normal,
        onCompletion: ((Result<ImageResponse, Error>) -> Void)? = nil,
        @ViewBuilder content: @escaping (Image) -> Content,
        @ViewBuilder placeholder: @escaping (ImageLoadPhase) -> Placeholder
    ) {
        self.request = request
        self.priority = priority
        self.onCompletion = onCompletion
        self.content = content
        self.placeholder = placeholder
    }

    var body: some View {
        if let request {
            LazyImage(request: request) { state in
                if let image = state.image {
                    content(image)
                } else if let error = state.error {
                    let reload = { attempt += 1 }
                    placeholder(error.isMissingImage ? .missing(reload: reload) : .failed(reload: reload))
                } else {
                    placeholder(.loading)
                }
            }
            .priority(priority)
            .onCompletion { onCompletion?($0) }
            .transition(.opacity)
            .id(attempt)
        } else {
            placeholder(.missing(reload: nil))
        }
    }
}

/// What a card image shows while it has no image: a spinner while loading, a
/// "not available" mark when there is nothing to load, and the reload button
/// when the download failed. Used by every single-card thumbnail so the three
/// states always look the same.
struct ImageStatusOverlay: View {
    let phase: ImageLoadPhase
    /// `false` for small thumbnails, where only icons fit.
    var showsLabel = true
    /// The card's page on the NYPL site. Offered when the catalog has no image
    /// for the card, since retrying cannot produce one and the NYPL page may
    /// still show it.
    var nyplURL: URL?

    var body: some View {
        switch phase {
        case .loading:
            ProgressView()
                .controlSize(showsLabel ? .regular : .small)
        case .missing(let reload):
            VStack(spacing: 6) {
                Image(systemName: "photo.badge.exclamationmark")
                    .font(showsLabel ? .title2 : .caption)
                if showsLabel {
                    Text(reload == nil ? "No image on file" : "Image unavailable")
                        .font(.caption)
                }
                if let reload {
                    ImageReloadButton(showsLabel: showsLabel, action: reload)
                } else if showsLabel, let nyplURL {
                    Link(destination: nyplURL) {
                        Label("View on NYPL", systemImage: "arrow.up.right.square")
                            .font(.caption)
                    }
                }
            }
            .foregroundStyle(.secondary)
        case .failed(let reload):
            ImageReloadButton(showsLabel: showsLabel, action: reload)
        }
    }
}

/// The standard "tap to reload" control shown over a failed image.
///
/// A nested button wins the tap over an enclosing `NavigationLink`, so it is
/// safe to overlay on grid cells: tapping the badge reloads, tapping anywhere
/// else on the cell still navigates.
struct ImageReloadButton: View {
    /// `false` for small thumbnails, where only the icon fits.
    var showsLabel = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.clockwise")
                    .font(showsLabel ? .body : .caption2)
                if showsLabel {
                    Text("Tap to reload")
                        .font(.caption)
                }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, showsLabel ? 10 : 4)
            .padding(.vertical, showsLabel ? 6 : 4)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reload image")
        #if os(iOS) || os(visionOS)
        .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 8))
        .hoverEffect(.highlight)
        #endif
    }
}

/// A placeholder fill that is visible on every platform, including over
/// visionOS glass, where `.quaternary` all but disappears.
extension ShapeStyle where Self == Color {
    static var placeholderFill: Color { Color(.systemFill) }
}
